import Combine

/// Takes the place of Combine's own in this module, and differs in one thing:
/// a change is told once it is made, not before.
///
/// SwiftUI may draw while it is being told, as it does on macOS 26 when another
/// change still waits. With Combine's it then reads the value from before, and
/// nothing tells it again: a panel is open and never appears.
@propertyWrapper
struct Published<Value> {
    private var value: Value
    /// Only for one that something follows by `$name`.
    private var subject: CurrentValueSubject<Value, Never>?

    init(wrappedValue: Value) { value = wrappedValue }

    @available(*, unavailable, message: "Only for the properties of an ObservableObject")
    var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }
    /// The value there is, then each that follows.
    @available(*, unavailable, message: "Only for the properties of an ObservableObject")
    var projectedValue: AnyPublisher<Value, Never> {
        get { fatalError() }
        set { fatalError() }
    }

    static subscript<Owner: ObservableObject>(
        _enclosingInstance owner: Owner,
        wrapped _: ReferenceWritableKeyPath<Owner, Value>,
        storage storage: ReferenceWritableKeyPath<Owner, Self>
    ) -> Value where Owner.ObjectWillChangePublisher == ObservableObjectPublisher {
        get { owner[keyPath: storage].value }
        set {
            owner[keyPath: storage].value = newValue
            owner[keyPath: storage].subject?.send(newValue)
            owner.objectWillChange.send()
        }
    }
    static subscript<Owner: ObservableObject>(
        _enclosingInstance owner: Owner,
        projected _: ReferenceWritableKeyPath<Owner, AnyPublisher<Value, Never>>,
        storage storage: ReferenceWritableKeyPath<Owner, Self>
    ) -> AnyPublisher<Value, Never> {
        get {
            if let s = owner[keyPath: storage].subject { return s.eraseToAnyPublisher() }
            let s = CurrentValueSubject<Value, Never>(owner[keyPath: storage].value)
            owner[keyPath: storage].subject = s
            return s.eraseToAnyPublisher()
        }
        set { fatalError("not settable") }
    }
}
