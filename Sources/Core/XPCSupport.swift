import Foundation

/// Objective-C compatible protocol exported by the privileged helper.
/// Sampling control, read-only performance snapshots, and—opt-in since v0.3—process enumeration and
/// termination of the connecting user's ordinary processes. There is no arbitrary command execution.
@objc public protocol TaskManagerHelperProtocol {
    /// Starts (or retimes) sampling. The reply is nil on success, or an NSError whose code is a `HelperError` raw value.
    func startSampling(intervalMilliseconds: Int, reply: @escaping (NSError?) -> Void)
    /// Stops sampling. The helper exits shortly afterwards, which also terminates powermetrics.
    func stopSampling(reply: @escaping () -> Void)
    /// Pushes one encoded `PerformanceSnapshot` per powermetrics sample.
    func snapshot(_ data: Data)

    /// Starts or stops process snapshot pushes. Apps only call this after seeing `helperProtocolVersion`
    /// in a snapshot, so older apps never receive selectors they do not implement.
    func setProcessStreaming(enabled: Bool, intervalMilliseconds: Int, reply: @escaping (NSError?) -> Void)
    /// Pushes one encoded `ProcessSnapshot` while process streaming is enabled.
    func processSnapshot(_ data: Data)
    /// On-demand argv lookup. The reply carries an encoded `ProcessDetails`, or nil when unavailable.
    func processDetails(pid: Int, reply: @escaping (Data?) -> Void)
    /// Sends SIGTERM, escalates to SIGKILL after a timeout, and replies with an encoded `ProcessTerminationResponse`.
    func terminateProcess(pid: Int, reply: @escaping (Data?) -> Void)
}

public enum XPCCoding {
    public static let interface: NSXPCInterface = {
        let interface = NSXPCInterface(with: TaskManagerHelperProtocol.self)
        let dataClasses = NSSet(array: [NSData.self]) as! Set<AnyHashable>
        interface.setClasses(dataClasses,
                             for: #selector(TaskManagerHelperProtocol.snapshot(_:)),
                             argumentIndex: 0, ofReply: false)
        interface.setClasses(dataClasses,
                             for: #selector(TaskManagerHelperProtocol.processSnapshot(_:)),
                             argumentIndex: 0, ofReply: false)
        interface.setClasses(dataClasses,
                             for: #selector(TaskManagerHelperProtocol.processDetails(pid:reply:)),
                             argumentIndex: 0, ofReply: true)
        interface.setClasses(dataClasses,
                             for: #selector(TaskManagerHelperProtocol.terminateProcess(pid:reply:)),
                             argumentIndex: 0, ofReply: true)
        return interface
    }()

    public static func encode(_ snapshot: PerformanceSnapshot) -> Data? {
        try? PropertyListEncoder().encode(snapshot)
    }

    public static func decode(_ data: Data) -> PerformanceSnapshot? {
        try? PropertyListDecoder().decode(PerformanceSnapshot.self, from: data)
    }

    public static func encode(_ snapshot: ProcessSnapshot) -> Data? {
        try? PropertyListEncoder().encode(snapshot)
    }

    public static func decodeProcessSnapshot(_ data: Data) -> ProcessSnapshot? {
        try? PropertyListDecoder().decode(ProcessSnapshot.self, from: data)
    }

    public static func encode(_ details: ProcessDetails) -> Data? {
        try? PropertyListEncoder().encode(details)
    }

    public static func decodeProcessDetails(_ data: Data) -> ProcessDetails? {
        try? PropertyListDecoder().decode(ProcessDetails.self, from: data)
    }

    public static func encode(_ response: ProcessTerminationResponse) -> Data? {
        try? PropertyListEncoder().encode(response)
    }

    public static func decodeTerminationResponse(_ data: Data) -> ProcessTerminationResponse? {
        try? PropertyListDecoder().decode(ProcessTerminationResponse.self, from: data)
    }

    public static func error(_ code: HelperError) -> NSError {
        NSError(domain: "com.m1.TaskManager.helper", code: code.rawValue)
    }
}
