import Foundation

/// Battery levels of connected Bluetooth audio (AirPods left/right/case), read from system_profiler.
enum BluetoothBattery {
    struct Levels: Equatable {
        var left: Int?
        var right: Int?
        var caseLevel: Int?
        var main: Int?

        var isEmpty: Bool { left == nil && right == nil && caseLevel == nil && main == nil }
    }

    static func fetch(deviceName: String, completion: @escaping @MainActor (Levels?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            task.arguments = ["SPBluetoothDataType", "-json"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            var levels: Levels?
            if (try? task.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                if let json = try? JSONSerialization.jsonObject(with: data) {
                    levels = find(deviceName, in: json)
                }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(levels) } }
        }
    }

    private static func find(_ name: String, in object: Any) -> Levels? {
        if let dict = object as? [String: Any] {
            for (key, value) in dict {
                if let props = value as? [String: Any], key == name || name.contains(key) || key.contains(name) {
                    let levels = parse(props)
                    if !levels.isEmpty { return levels }
                }
                if let found = find(name, in: value) { return found }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let found = find(name, in: value) { return found }
            }
        }
        return nil
    }

    private static func parse(_ props: [String: Any]) -> Levels {
        func percent(_ key: String) -> Int? {
            guard let text = props[key] as? String else { return nil }
            return Int(text.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
        }
        return Levels(left: percent("device_batteryLevelLeft"),
                      right: percent("device_batteryLevelRight"),
                      caseLevel: percent("device_batteryLevelCase"),
                      main: percent("device_batteryLevelMain"))
    }
}
