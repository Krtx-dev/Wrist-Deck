import WristDeckCore
/// Everything exchanged between the Watch and its iPhone.
enum WatchPacket: Codable { case hello, state(connected: Bool, host: HostState), message(LinkMessage) }
