import AppKit

/// Shows a window above the lock screen the way notch apps do: by moving it into a private
/// SkyLight space that sits at an absolute level above the login window.
@MainActor
enum LockScreenSpace {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias CreateFn = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias LevelFn = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias ShowFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddFn = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    private static func fn<T>(_ name: String, _ t: T.Type) -> T? { handle.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: t) } }
    private static var space: Int32 = 0
    private static var delegated = Set<Int>()

    /// Moves the window into the lock-screen space (once). Returns false if SkyLight isn't available.
    @discardableResult
    static func attach(_ window: NSWindow) -> Bool {
        guard !delegated.contains(window.windowNumber) else { return true }
        // Without this, macOS refuses to draw the window while the login window is up.
        window.canBecomeVisibleWithoutLogin = true
        guard let conn = fn("SLSMainConnectionID", ConnFn.self)?(),
              let create = fn("SLSSpaceCreate", CreateFn.self),
              let level = fn("SLSSpaceSetAbsoluteLevel", LevelFn.self),
              let show = fn("SLSShowSpaces", ShowFn.self),
              let add = fn("SLSSpaceAddWindowsAndRemoveFromSpaces", AddFn.self) else { return false }
        if space == 0 {
            space = create(conn, 1, 0)
            // 400 puts the space above the lock screen's own layer; lower levels end up behind it
            // and only show while the lock screen fades out.
            _ = level(conn, space, 400)
            _ = show(conn, [space] as CFArray)
        }
        _ = add(conn, space, [window.windowNumber] as CFArray, 7)
        delegated.insert(window.windowNumber)
        return true
    }
}
