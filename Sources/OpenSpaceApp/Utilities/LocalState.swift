import SwiftUI

/// Property wrapper backed by `SwiftUI.State<Value>` without invoking Xcode-only
/// `SwiftUIMacros.StateMacro` when building with Apple Command Line Tools.
@propertyWrapper
struct LocalState<Value>: DynamicProperty {
    private var storage: State<Value>

    init(wrappedValue: Value) {
        self.storage = State(initialValue: wrappedValue)
    }

    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }

    var projectedValue: Binding<Value> {
        storage.projectedValue
    }
}

extension LocalState where Value: ExpressibleByNilLiteral {
    init() {
        self.storage = State(initialValue: nil)
    }
}
