import Foundation

/// Snapshots contain only value objects, never image copies or rendered frames.
@MainActor
final class AnnotationDocument {
    private(set) var objects: [AnnotationObject] = []
    private var undoStack: [[AnnotationObject]] = []
    private var redoStack: [[AnnotationObject]] = []
    var onChange: (() -> Void)?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func replace(with next: [AnnotationObject]) {
        guard next != objects else { return }
        undoStack.append(objects)
        redoStack.removeAll()
        objects = next
        onChange?()
    }

    func reset() {
        objects.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
        onChange?()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(objects)
        objects = previous
        onChange?()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(objects)
        objects = next
        onChange?()
    }
}
