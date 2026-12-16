import SwiftUI

/// The Command Line Tools SDK declares `@State` as a macro but doesn't ship its
/// compiler plugin. This alias uses SwiftUI's `State` property wrapper directly,
/// so the app builds without a full Xcode install.
typealias ViewState<Value> = SwiftUI.State<Value>
