import SwiftUI

/// Since the macOS 26.5 SDK, `@State` is a macro whose plugin ships only with Xcode,
/// so it does not compile with the Command Line Tools. The alias reaches the property wrapper.
typealias ViewState<Value> = SwiftUI.State<Value>
