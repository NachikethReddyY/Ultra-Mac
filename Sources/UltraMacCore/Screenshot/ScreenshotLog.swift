import OSLog

/// Logs for captures, text recognition and the screenshot library. Read them with
/// `/usr/bin/log show --predicate 'subsystem == "com.funmac.app" AND category == "Screenshot"'`.
enum ScreenshotLog {
    static let log = Logger(subsystem: "com.funmac.app", category: "Screenshot")
}
