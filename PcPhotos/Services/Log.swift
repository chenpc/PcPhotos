import os

enum Log {
    static let player = Logger(subsystem: "com.pcphotos.PcPhotos", category: "player")
    static let gyro   = Logger(subsystem: "com.pcphotos.PcPhotos", category: "gyro")

    static func debug(_ logger: Logger, _ message: @autoclosure @escaping () -> String) {
        #if DEBUG
        logger.debug("\(message(), privacy: .public)")
        #endif
    }
}
