import os

/// Timings and error codes only. Never captured text.
enum Log {
    static let app = Logger(subsystem: "local.grab.textcapture", category: "capture")
}
