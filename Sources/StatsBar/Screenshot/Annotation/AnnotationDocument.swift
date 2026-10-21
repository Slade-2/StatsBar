import Foundation

/// Snapshots contain only value objects, never image copies or rendered frames.
@MainActor
final class AnnotationDocument {
    private(set) var objects: [AnnotationObject] = []
    private var undoStack: [[AnnotationObject]] = []
    private var redoStack: [[AnnotationObject]] = []
    private var continuousStart: [AnnotationObject]?
    var onChange: (() -> Void)?

    var canUndo: Bool { !undoStack.isEmpty || (continuousStart != nil && continuousStart != objects) }
    var canRedo: Bool { !redoStack.isEmpty && continuousStart == nil }

    func replace(with next: [AnnotationObject]) {
        guard next != objects else { return }
        if continuousStart == nil { undoStack.append(objects) }
        redoStack.removeAll()
        objects = next
        onChange?()
    }

    func beginContinuousChange() {
        if continuousStart == nil { continuousStart = objects }
    }

    func endContinuousChange() {
        guard let start = continuousStart else { return }
        continuousStart = nil
        if start != objects { undoStack.append(start); redoStack.removeAll() }
        onChange?()
    }

    func reset() {
        continuousStart = nil
        objects.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
        onChange?()
    }

    func undo() {
        endContinuousChange()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(objects)
        objects = previous
        onChange?()
    }

    func redo() {
        endContinuousChange()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(objects)
        objects = next
        onChange?()
    }
}
