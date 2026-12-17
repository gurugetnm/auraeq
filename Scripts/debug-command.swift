// Send a debug command to a running AuraEQ that was launched with
//   defaults write com.gurugetnm.auraeq AuraEQDebugDiagnostics -bool true
// Usage: Scripts/debug-command.sh <preset|eq|restart|probe> [argument]
import Foundation
let args = CommandLine.arguments.dropFirst()
guard let command = args.first else {
    FileHandle.standardError.write("usage: debug-command <preset|eq|restart|probe> [argument]\n".data(using: .utf8)!)
    exit(2)
}
let argument = args.dropFirst().first
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.gurugetnm.auraeq.debug." + command),
    object: argument, userInfo: nil, deliverImmediately: true)
