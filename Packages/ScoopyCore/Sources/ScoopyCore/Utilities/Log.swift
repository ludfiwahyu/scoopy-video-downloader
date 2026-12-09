import os

/// Loggers per subsystem area. View output in Console.app with `subsystem:com.ludfiwahyu.ScoopyVideo`.
enum Log {
    private static let subsystem = "com.ludfiwahyu.ScoopyVideo"

    static let extraction = Logger(subsystem: subsystem, category: "extraction")
    static let download = Logger(subsystem: subsystem, category: "download")
    static let postProcessing = Logger(subsystem: subsystem, category: "post-processing")
}
