import Foundation
import Darwin
import Combine

struct DLNADevice: Identifiable, Hashable {
    var id: String { location }
    var name: String
    var location: String
    var controlURL: String
}

@MainActor
final class DLNAManager: ObservableObject {
    static let shared = DLNAManager()

    @Published private(set) var devices: [DLNADevice] = []
    @Published private(set) var discovering = false
    @Published private(set) var lastError: String = ""

    private init() {}

    func discover() async {
        if discovering { return }
        discovering = true
        lastError = ""
        devices = []

        let locations = await Task.detached(priority: .userInitiated) {
            Self.searchSSDP()
        }.value

        var found: [DLNADevice] = []
        for loc in Set(locations) {
            if let d = await Self.describe(loc) {
                found.append(d)
            }
        }
        devices = found
        discovering = false
        if found.isEmpty {
            lastError = "没找到可投屏设备：确认电视和手机在同一个 Wi-Fi，且电视支持 DLNA。"
        }
        AppLog.i("DLNA", "发现 \(found.count) 台设备")
    }

    func cast(url: String, to device: DLNADevice) async throws {
        guard url.lowercased().contains(".mp4") else {
            throw SourceError.message("投屏只支持直链 MP4；HLS（.m3u8）需要电视自己支持，暂不能投。")
        }
        try await Self.soap(device.controlURL,
                            action: "SetAVTransportURI",
                            body: """
                            <InstanceID>0</InstanceID>
                            <CurrentURI>\(Self.escapeXML(url))</CurrentURI>
                            <CurrentURIMetaData></CurrentURIMetaData>
                            """)
        try await Self.soap(device.controlURL, action: "Play",
                            body: "<InstanceID>0</InstanceID><Speed>1</Speed>")
    }

    // MARK: - SSDP

    nonisolated private static func searchSSDP() -> [String] {
        let sock = socket(AF_INET, SOCK_DGRAM, 0)
        guard sock >= 0 else { return [] }
        defer { close(sock) }

        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(1900).bigEndian
        addr.sin_addr.s_addr = inet_addr("239.255.255.250")

        let message = """
        M-SEARCH * HTTP/1.1\r
        HOST: 239.255.255.250:1900\r
        MAN: "ssdp:discover"\r
        MX: 2\r
        ST: urn:schemas-upnp-org:device:MediaRenderer:1\r
        \r

        """

        let sent = message.withCString { ptr -> Int in
            withUnsafePointer(to: &addr) { a in
                a.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(sock, ptr, message.utf8.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent > 0 else { return [] }

        var locations: [String] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(4)

        while Date() < deadline {
            let n = recvfrom(sock, &buffer, buffer.count, 0, nil, nil)
            if n <= 0 { continue }
            guard let text = String(bytes: buffer[0..<n], encoding: .utf8) else { continue }
            for line in text.components(separatedBy: "\r\n") {
                let lower = line.lowercased()
                if lower.hasPrefix("location:") {
                    let value = line.dropFirst("location:".count).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty && !locations.contains(value) { locations.append(value) }
                }
            }
        }
        return locations
    }

    nonisolated private static func describe(_ location: String) async -> DLNADevice? {
        guard let url = URL(string: location),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let xml = String(data: data, encoding: .utf8) else { return nil }

        let name = firstMatch(xml, "<friendlyName>([^<]+)</friendlyName>") ?? "DLNA 设备"
        let control = firstMatch(xml,
            "<service>(?:(?!</service>).)*AVTransport(?:(?!</service>).)*<controlURL>([^<]+)</controlURL>",
            options: [.regularExpression, .dotMatchesLineSeparators]) ?? ""
        guard !control.isEmpty else { return nil }
        let absolute = URL(string: control, relativeTo: url)?.absoluteString ?? control
        return DLNADevice(name: name, location: location, controlURL: absolute)
    }

    nonisolated private static func firstMatch(_ text: String, _ pattern: String,
                                               options: NSRegularExpression.Options = [.regularExpression]) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - SOAP

    nonisolated private static func soap(_ controlURL: String, action: String, body: String) async throws {
        guard let url = URL(string: controlURL) else {
            throw SourceError.message("投屏地址不合法")
        }
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
        <s:Body>
        <u:\(action) xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
        \(body)
        </u:\(action)>
        </s:Body>
        </s:Envelope>
        """
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("urn:schemas-upnp-org:service:AVTransport:1#\(action)", forHTTPHeaderField: "SOAPACTION")
        req.httpBody = Data(xml.utf8)

        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SourceError.message("电视拒绝了投屏请求")
        }
    }

    nonisolated private static func escapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

struct CastSheet: View {
    let url: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var dlna = DLNAManager.shared
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                VStack(spacing: 12) {
                    if dlna.discovering {
                        LoadingHint(text: "正在搜索局域网设备…")
                    } else if dlna.devices.isEmpty {
                        EmptyHint(text: dlna.lastError.isEmpty ? "没找到设备" : dlna.lastError,
                                  icon: "airplayvideo")
                    } else {
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(dlna.devices) { d in
                                    Button {
                                        Task {
                                            do {
                                                try await dlna.cast(url: url, to: d)
                                                await MainActor.run {
                                                    message = "已投到「\(d.name)」"
                                                }
                                            } catch {
                                                await MainActor.run { message = error.localizedDescription }
                                            }
                                        }
                                    } label: {
                                        HStack {
                                            Image(systemName: "tv")
                                                .foregroundStyle(AppColor.accent)
                                            Text(d.name)
                                                .font(.system(size: 14))
                                                .foregroundStyle(AppColor.text)
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 11))
                                                .foregroundStyle(AppColor.sub)
                                        }
                                        .padding(14)
                                        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(16)
                        }
                    }
                }
            }
            .navigationTitle("投屏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新搜索") { Task { await dlna.discover() } }
                }
            }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了", role: .cancel) { message = nil }
            } message: {
                Text(message ?? "")
            }
            .task { await dlna.discover() }
        }
    }
}