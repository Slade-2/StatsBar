#include "CSMC.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum {
    kSMCHandleYPCEvent = 2
};

enum {
    kSMCReadKey = 5,
    kSMCGetKeyInfo = 9,
    kSMCGetKeyFromIndex = 8
};

typedef struct {
    uint8_t major;
    uint8_t minor;
    uint8_t build;
    uint8_t reserved;
    uint16_t release;
} SMCVersion;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} SMCKeyInfoData;

typedef struct {
    uint32_t key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData;

typedef struct {
    uint32_t key;
    uint32_t size;
    uint32_t dataType;
} SMCTemperatureKey;

struct StatsBarSMC {
    io_connect_t connection;
    SMCTemperatureKey *keys;
    size_t keyCount;
};

static uint32_t fourCharacterCode(const char *text) {
    uint32_t value = 0;
    for (size_t index = 0; index < 4; index += 1) {
        value = (value << 8) | (uint8_t)text[index];
    }
    return value;
}

static bool smcCall(
    io_connect_t connection,
    SMCKeyData *input,
    SMCKeyData *output
) {
    size_t outputSize = sizeof(*output);
    kern_return_t result = IOConnectCallStructMethod(
        connection,
        kSMCHandleYPCEvent,
        input,
        sizeof(*input),
        output,
        &outputSize
    );
    return result == KERN_SUCCESS;
}

static double decodeTemperature(
    const uint8_t *bytes,
    uint32_t dataType,
    uint32_t dataSize
) {
    if (dataType == fourCharacterCode("flt ") && dataSize >= 4) {
        uint32_t bits = (uint32_t)bytes[0]
            | ((uint32_t)bytes[1] << 8)
            | ((uint32_t)bytes[2] << 16)
            | ((uint32_t)bytes[3] << 24);
        float value = 0;
        memcpy(&value, &bits, sizeof(value));
        return isfinite(value) ? (double)value : NAN;
    }

    if (dataType == fourCharacterCode("sp78") && dataSize >= 2) {
        int16_t fixed = (int16_t)(((uint16_t)bytes[0] << 8) | bytes[1]);
        return (double)fixed / 256.0;
    }

    return NAN;
}

static bool readKey(
    io_connect_t connection,
    uint32_t key,
    uint32_t size,
    SMCKeyData *output
) {
    SMCKeyData input = {0};
    input.key = key;
    input.keyInfo.dataSize = size;
    input.data8 = kSMCReadKey;
    return smcCall(connection, &input, output);
}

static bool readKeyInfo(
    io_connect_t connection,
    uint32_t key,
    SMCKeyData *output
) {
    SMCKeyData input = {0};
    input.key = key;
    input.data8 = kSMCGetKeyInfo;
    return smcCall(connection, &input, output);
}

static bool keyForIndex(
    io_connect_t connection,
    uint32_t index,
    uint32_t *key
) {
    SMCKeyData input = {0};
    SMCKeyData output = {0};
    input.data8 = kSMCGetKeyFromIndex;
    input.data32 = index;
    if (!smcCall(connection, &input, &output) || output.key == 0) {
        return false;
    }
    *key = output.key;
    return true;
}

static uint32_t keyCount(io_connect_t connection) {
    SMCKeyData output = {0};
    if (!readKey(
        connection,
        fourCharacterCode("#KEY"),
        4,
        &output
    )) {
        return 0;
    }
    return ((uint32_t)output.bytes[0] << 24)
        | ((uint32_t)output.bytes[1] << 16)
        | ((uint32_t)output.bytes[2] << 8)
        | output.bytes[3];
}

static bool isCPUTemperatureKey(uint32_t key) {
    uint8_t first = (uint8_t)(key >> 24);
    uint8_t second = (uint8_t)(key >> 16);
    return first == 'T' && (second == 'p' || second == 'e');
}

static void appendTemperatureKey(
    struct StatsBarSMC *sampler,
    uint32_t key,
    uint32_t size,
    uint32_t dataType
) {
    SMCTemperatureKey *keys = realloc(
        sampler->keys,
        sizeof(SMCTemperatureKey) * (sampler->keyCount + 1)
    );
    if (keys == NULL) {
        return;
    }
    sampler->keys = keys;
    sampler->keys[sampler->keyCount].key = key;
    sampler->keys[sampler->keyCount].size = size;
    sampler->keys[sampler->keyCount].dataType = dataType;
    sampler->keyCount += 1;
}

StatsBarSMC *StatsBarSMCCreate(void) {
    io_service_t service = IOServiceGetMatchingService(
        kIOMainPortDefault,
        IOServiceMatching("AppleSMC")
    );
    if (service == 0) {
        return NULL;
    }

    io_connect_t connection = 0;
    kern_return_t openResult = IOServiceOpen(
        service,
        mach_task_self_,
        0,
        &connection
    );
    IOObjectRelease(service);
    if (openResult != KERN_SUCCESS) {
        return NULL;
    }

    struct StatsBarSMC *sampler = calloc(1, sizeof(struct StatsBarSMC));
    if (sampler == NULL) {
        IOServiceClose(connection);
        return NULL;
    }
    sampler->connection = connection;

    uint32_t count = keyCount(connection);
    for (uint32_t index = 0; index < count; index += 1) {
        uint32_t key = 0;
        if (!keyForIndex(connection, index, &key)
            || !isCPUTemperatureKey(key)) {
            continue;
        }

        SMCKeyData info = {0};
        if (!readKeyInfo(connection, key, &info)) {
            continue;
        }

        uint32_t dataType = info.keyInfo.dataType;
        if (dataType != fourCharacterCode("flt ")
            && dataType != fourCharacterCode("sp78")) {
            continue;
        }
        appendTemperatureKey(
            sampler,
            key,
            info.keyInfo.dataSize,
            dataType
        );
    }

    if (sampler->keyCount == 0) {
        StatsBarSMCRelease(sampler);
        return NULL;
    }
    return sampler;
}

void StatsBarSMCRelease(StatsBarSMC *sampler) {
    if (sampler == NULL) {
        return;
    }
    if (sampler->connection != 0) {
        IOServiceClose(sampler->connection);
    }
    free(sampler->keys);
    free(sampler);
}

bool StatsBarSMCReadMaxCPUTemperature(
    StatsBarSMC *sampler,
    double *temperatureCelsius
) {
    if (sampler == NULL || temperatureCelsius == NULL) {
        return false;
    }

    double maximum = -INFINITY;
    for (size_t index = 0; index < sampler->keyCount; index += 1) {
        SMCTemperatureKey key = sampler->keys[index];
        SMCKeyData output = {0};
        if (!readKey(
            sampler->connection,
            key.key,
            key.size,
            &output
        )) {
            continue;
        }

        double value = decodeTemperature(
            output.bytes,
            key.dataType,
            key.size
        );
        if (isfinite(value) && value > 0 && value < 150 && value > maximum) {
            maximum = value;
        }
    }

    if (!isfinite(maximum)) {
        return false;
    }
    *temperatureCelsius = maximum;
    return true;
}
