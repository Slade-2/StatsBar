#ifndef CSMC_H
#define CSMC_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct StatsBarSMC StatsBarSMC;

StatsBarSMC *StatsBarSMCCreate(void);
void StatsBarSMCRelease(StatsBarSMC *sampler);
bool StatsBarSMCReadMaxCPUTemperature(
    StatsBarSMC *sampler,
    double *temperatureCelsius
);

#ifdef __cplusplus
}
#endif

#endif
