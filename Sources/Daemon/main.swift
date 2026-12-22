import Foundation
import os
import TaskManagerCore

// TaskManagerHelper
//
// A launchd daemon registered on demand by TaskManager through SMAppService. It is not kept alive:
// the plist has no RunAtLoad/KeepAlive, so launchd only starts it when the app opens an XPC connection.
// When the app stops sampling the helper stays up idle for launchd's 10 s minimum runtime (so a quick
// resume reuses it instead of waiting on a throttled respawn), then exits; when the connection goes away
// it exits right after reaping powermetrics.
//
// The process tree is deliberately shallow: helper -> powermetrics. powermetrics is started in its own
// process group by Foundation's Process, and the helper terminates it explicitly before exiting. If the
// helper is killed hard, launchd tears down the job's process group, which includes powermetrics.

private let log = Logger(subsystem: "com.m1.TaskManager.helper", category: "main")

// powermetrics must run as root.
guard geteuid() == 0 else {
    log.error("helper must run as root")
    exit(EXIT_FAILURE)
}

// A daemon should never inherit a controlling terminal or unexpected stdio.
let listener = NSXPCListener(machServiceName: HelperConstants.machServiceName)
let delegate = HelperDelegate()
listener.delegate = delegate
log.info("helper listening on \(HelperConstants.machServiceName, privacy: .public) v\(HelperConstants.helperVersion, privacy: .public)")
listener.activate()
dispatchMain()
