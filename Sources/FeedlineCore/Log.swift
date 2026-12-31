import os

/// Shown by Console and by `log show --predicate 'subsystem == "io.github.kortesaas.feedline"'`.
public enum Log {
    public static let stream = Logger(subsystem: "io.github.kortesaas.feedline", category: "stream")
    public static let source = Logger(subsystem: "io.github.kortesaas.feedline", category: "source")
    public static let switching = Logger(subsystem: "io.github.kortesaas.feedline", category: "switching")
    static let remote = Logger(subsystem: "io.github.kortesaas.feedline", category: "remote")
}
