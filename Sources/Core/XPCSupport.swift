import Foundation

/// Objective-C compatible protocol exported by the privileged helper.
/// Only sampling control and read-only snapshots cross this boundary; there is no process-control surface.
@objc public protocol TaskManagerHelperProtocol {
    /// Starts (or retimes) sampling. The reply is nil on success, or an NSError whose code is a `HelperError` raw value.
    func startSampling(intervalMilliseconds: Int, reply: @escaping (NSError?) -> Void)
    /// Stops sampling. The helper exits shortly afterwards, which also terminates powermetrics.
    func stopSampling(reply: @escaping () -> Void)
    /// Pushes one encoded `PerformanceSnapshot` per powermetrics sample.
    func snapshot(_ data: Data)
}

public enum XPCCoding {
    public static let interface: NSXPCInterface = {
        let interface = NSXPCInterface(with: TaskManagerHelperProtocol.self)
        interface.setClasses(NSSet(array: [NSData.self]) as! Set<AnyHashable>,
                             for: #selector(TaskManagerHelperProtocol.snapshot(_:)),
                             argumentIndex: 0, ofReply: false)
        return interface
    }()

    public static func encode(_ snapshot: PerformanceSnapshot) -> Data? {
        try? PropertyListEncoder().encode(snapshot)
    }

    public static func decode(_ data: Data) -> PerformanceSnapshot? {
        try? PropertyListDecoder().decode(PerformanceSnapshot.self, from: data)
    }

    public static func error(_ code: HelperError) -> NSError {
        NSError(domain: "com.m1.TaskManager.helper", code: code.rawValue)
    }
}
