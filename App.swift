import SwiftUI
import CoreImage

/// 外部コマンドを実行して出力を返す。seconds を過ぎたら止める(dns-sd は自分では終了しないため)
func run(_ path: String, _ args: [String], seconds: Double) -> String {
    let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    FileManager.default.createFile(atPath: out.path, contents: nil)
    defer { try? FileManager.default.removeItem(at: out) }
    guard let handle = try? FileHandle(forWritingTo: out) else { return "" }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    process.standardOutput = handle
    process.standardError = handle
    guard (try? process.run()) != nil else { return "" }
    let deadline = Date().addingTimeInterval(seconds)
    while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
    if process.isRunning { process.terminate() }
    process.waitUntilExit()
    return (try? String(contentsOf: out, encoding: .utf8)) ?? ""
}

enum ADB {
    static let path: String = {
        let env = ProcessInfo.processInfo.environment
        let sdk = env["ANDROID_HOME"] ?? NSHomeDirectory() + "/Library/Android/sdk"
        return sdk + "/platform-tools/adb"
    }()

    static func call(_ args: [String], seconds: Double = 20) -> String {
        run(path, args, seconds: seconds)
    }
}

enum Bonjour {
    static let pairing = "_adb-tls-pairing._tcp"
    static let connect = "_adb-tls-connect._tcp"

    static func browse(_ type: String, seconds: Double) -> [String] {
        let text = run("/usr/bin/dns-sd", ["-B", type, "local."], seconds: seconds)
        let names = text.split(separator: "\n")
            .filter { $0.contains(" Add ") }
            .compactMap { $0.split(separator: " ").last.map(String.init) }
        return Array(Set(names)).sorted()
    }

    /// サービス名から "IPアドレス:ポート" を引く
    static func resolve(_ name: String, _ type: String) -> String? {
        let lookup = run("/usr/bin/dns-sd", ["-L", name, type, "local."], seconds: 3)
        guard let found = lookup.firstMatch(of: #/can be reached at (\S+):(\d+) /#) else { return nil }
        let query = run("/usr/bin/dns-sd", ["-G", "v4", String(found.1)], seconds: 3)
        guard let ip = query.matches(of: #/(\d{1,3}\.){3}\d{1,3}/#).last else { return nil }
        return "\(ip.0):\(found.2)"
    }
}

func qrImage(_ text: String) -> NSImage? {
    guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
    filter.setValue(Data(text.utf8), forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let code = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 14, y: 14)) else { return nil }
    let canvas = code.extent.insetBy(dx: -56, dy: -56)
    let image = code.composited(over: CIImage(color: .white).cropped(to: canvas))
    guard let cg = CIContext().createCGImage(image, from: canvas) else { return nil }
    return NSImage(cgImage: cg, size: canvas.size)
}

func randomHex(_ bytes: Int) -> String {
    (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
}

/// 接続中の端末を "機種名 (アドレス)" の形で返す
func connectedDevices() -> [String] {
    var found: [(serial: String, model: String)] = []
    for line in ADB.call(["devices", "-l"]).split(separator: "\n") {
        let fields = line.split(separator: " ")
        guard fields.count > 1, fields[1] == "device" else { continue }
        let model = fields.first { $0.hasPrefix("model:") }?.dropFirst(6) ?? "不明な機種"
        found.append((String(fields[0]), model.replacingOccurrences(of: "_", with: " ")))
    }
    // ワイヤレス接続は adb の自動接続と二重に出るため、同じ機種が IP で出ていれば片方を省く
    let byIP = Set(found.filter { !$0.serial.contains("._adb-tls-connect") }.map(\.model))
    return found.filter { !$0.serial.contains("._adb-tls-connect") || !byIP.contains($0.model) }
        .map { "\($0.model)  (\($0.serial))" }
}

/// ペア設定済みで待ち受け中の端末に接続する。only を指定するとそのIPだけ
/// 戻り値が false なら、adb サーバーが端末への経路を失っている
func connectAdvertised(only ip: String? = nil) -> Bool {
    var reachable = true
    // offline のまま残った接続があると connect が "already connected" で素通りするため、先に外す
    for line in ADB.call(["devices"]).split(separator: "\n") {
        let fields = line.split(whereSeparator: \.isWhitespace)
        if fields.count == 2, fields[1] == "offline", fields[0].contains(":") {
            _ = ADB.call(["disconnect", String(fields[0])])
        }
    }
    for name in Bonjour.browse(Bonjour.connect, seconds: 4) {
        guard let address = Bonjour.resolve(name, Bonjour.connect) else { continue }
        if let ip, !address.hasPrefix(ip + ":") { continue }
        if ADB.call(["connect", address]).contains("No route to host") { reachable = false }
    }
    return reachable
}

func restartServer() {
    _ = ADB.call(["kill-server"])
    _ = ADB.call(["start-server"])
}

/// macOS のローカルネットワーク許可がないまま残った adb サーバーは "No route to host" になるため、
/// その場合だけ起動し直してもう一度つなぐ
func connectWithRetry(only ip: String? = nil) {
    if !connectAdvertised(only: ip) {
        restartServer()
        _ = connectAdvertised(only: ip)
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var qr: NSImage?
    @Published var status = ""
    @Published var devices: [String] = []
    @Published var busy = false
    private var task: Task<Void, Never>?

    func pair() {
        start { model in
            let name = "studio-" + randomHex(4)
            let password = randomHex(6)
            model.qr = qrImage("WIFI:T:ADB;S:\(name);P:\(password);;")
            model.status = "端末の「QRコードによるデバイスのペア設定」で読み取ってください"

            let deadline = Date().addingTimeInterval(120)
            var found: String?
            while found == nil && Date() < deadline && !Task.isCancelled {
                found = await background {
                    Bonjour.browse(Bonjour.pairing, seconds: 2).contains(name)
                        ? Bonjour.resolve(name, Bonjour.pairing) : nil
                }
            }
            if Task.isCancelled { return }
            model.qr = nil
            guard let address = found else {
                model.status = "時間切れです。「QRコードを作り直す」を押してください"
                return
            }
            model.status = "ペア設定中…"
            let result = await background {
                let first = ADB.call(["pair", address, password])
                if first.contains("Successfully paired") { return first }
                restartServer()
                return ADB.call(["pair", address, password])
            }
            if Task.isCancelled { return }
            guard result.contains("Successfully paired") else {
                model.status = "ペア設定に失敗しました。「adbを再起動」してからやり直してください\n\(result)"
                return
            }
            model.status = "接続中…"
            let ip = String(address.split(separator: ":")[0])
            await background { connectWithRetry(only: ip) }
            await model.refresh("ペア設定できました")
        }
    }

    func reconnect() {
        start { model in
            model.qr = nil
            model.status = "ペア設定済みの端末を探しています…"
            await background { connectWithRetry() }
            await model.refresh("接続を確認しました")
        }
    }

    func restartADB() {
        start { model in
            model.qr = nil
            model.status = "adb を再起動中…"
            await background { restartServer() }
            if Task.isCancelled { return }
            model.pair()
        }
    }

    private func refresh(_ success: String) async {
        let found = await background { connectedDevices() }
        if Task.isCancelled { return }
        devices = found
        status = found.isEmpty ? "接続できた端末がありません。ワイヤレスデバッグがONか確認してください" : success
    }

    private func start(_ work: @escaping @MainActor (Model) async -> Void) {
        task?.cancel()
        guard FileManager.default.isExecutableFile(atPath: ADB.path) else {
            status = "adb が見つかりません: \(ADB.path)"
            return
        }
        busy = true
        task = Task {
            await work(self)
            if !Task.isCancelled { busy = false }
        }
    }
}

func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await Task.detached(operation: work).value
}

struct ContentView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                if let qr = model.qr {
                    Image(nsImage: qr).interpolation(.none).resizable().scaledToFit()
                } else if model.busy {
                    ProgressView()
                } else {
                    Image(systemName: model.devices.isEmpty ? "iphone.slash" : "checkmark.circle.fill")
                        .font(.system(size: 72)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 280, height: 280)
            Text(model.status).multilineTextAlignment(.center).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(model.devices, id: \.self) { Text($0).font(.callout.monospaced()) }
            HStack {
                Button("QRコードを作り直す") { model.pair() }
                Button("ペア済みの端末に接続") { model.reconnect() }
            }
            Button("adbを再起動") { model.restartADB() }.buttonStyle(.link)
        }
        .padding(24)
        .frame(width: 420)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PairApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Model()

    var body: some Scene {
        Window("ADB QRペア", id: "main") {
            ContentView(model: model).onAppear { model.pair() }
        }
        .windowResizability(.contentSize)
    }
}
