import AppKit
import Charts
import Combine
import CoreFoundation
import Darwin
import Foundation
import IOKit
import Metal
import Network
import SwiftUI

private let allowedOrigins: Set<String> = [
  "https://tornil.it", "https://www.tornil.it",
  "http://localhost:8000", "http://127.0.0.1:8000"
]

private func registryProperties(_ entry: io_registry_entry_t) -> [String: Any] {
  var value: Unmanaged<CFMutableDictionary>?
  guard IORegistryEntryCreateCFProperties(entry, &value, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
  return value?.takeRetainedValue() as? [String: Any] ?? [:]
}
private func unsigned(_ value: Any?) -> UInt64? {
  guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
  return UInt64(number.stringValue)
}
private struct GPUClient { let id: UInt64; let pid: Int32; let time: UInt64 }

private final class SnapshotCollector {
  private var previousClients: [UInt64: GPUClient] = [:]
  private var previousTime = ProcessInfo.processInfo.systemUptime
  private let lock = NSLock()

  func snapshot() -> [String: Any] {
    lock.lock(); defer { lock.unlock() }
    let now = ProcessInfo.processInfo.systemUptime
    let elapsed = now - previousTime
    let gpu = readGPU()
    var current: [UInt64: GPUClient] = [:]
    var rates: [Int32: Double] = [:]
    for client in gpu.clients {
      current[client.id] = client
      if let old = previousClients[client.id], old.pid == client.pid,
         client.time >= old.time, elapsed > 0, elapsed <= 30 {
        rates[client.pid, default: 0] += Double(client.time - old.time) / 1_000_000_000 / elapsed * 100
      }
    }
    previousClients = current; previousTime = now
    return ["protocol": 1, "sampledAt": Date().timeIntervalSince1970,
            "device": gpu.device, "memory": readMemory(), "processes": readProcesses(rates: rates)]
  }

  private func readGPU() -> (device: [String: Any], clients: [GPUClient]) {
    let devices = MTLCopyAllDevices()
    var device: [String: Any] = ["name": devices.first?.name ?? "Apple GPU",
      "utilization": NSNull(), "renderer": NSNull(), "tiler": NSNull(),
      "memoryUsed": NSNull(), "memoryAllocated": NSNull()]
    var clients: [GPUClient] = []; var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return (device, clients) }
    defer { IOObjectRelease(iterator) }
    while true {
      let accelerator = IOIteratorNext(iterator); if accelerator == 0 { break }
      defer { IOObjectRelease(accelerator) }
      let props = registryProperties(accelerator)
      let stats = props["PerformanceStatistics"] as? [String: Any] ?? [:]
      let utilization = (stats["Device Utilization %"] as? NSNumber)?.doubleValue ?? (stats["GPU Activity(%)"] as? NSNumber)?.doubleValue
      if let utilization, (0...100).contains(utilization) { device["utilization"] = utilization }
      if let value = stats["Renderer Utilization %"] as? NSNumber { device["renderer"] = value }
      if let value = stats["Tiler Utilization %"] as? NSNumber { device["tiler"] = value }
      if let value = unsigned(stats["In use system memory"]) { device["memoryUsed"] = value }
      if let value = unsigned(stats["Alloc system memory"]) { device["memoryAllocated"] = value }
      var children: io_iterator_t = 0
      guard IORegistryEntryCreateIterator(accelerator, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &children) == KERN_SUCCESS else { continue }
      defer { IOObjectRelease(children) }
      while true {
        let child = IOIteratorNext(children); if child == 0 { break }
        defer { IOObjectRelease(child) }
        let childProps = registryProperties(child)
        guard let creator = childProps["IOUserClientCreator"] as? String, creator.hasPrefix("pid "),
              let pidText = creator.dropFirst(4).split(separator: ",", maxSplits: 1).first,
              let pid = Int32(pidText), pid > 0, let clientID = registryID(child) else { continue }
        if let total = unsigned(childProps["accumulatedGPUTime"]) { clients.append(GPUClient(id: clientID, pid: pid, time: total)) }
        else if let usage = childProps["AppUsage"] as? [[String: Any]], !usage.isEmpty {
          var total: UInt64 = 0; var valid = true
          for item in usage {
            guard let amount = unsigned(item["accumulatedGPUTime"]) else { valid = false; break }
            let sum = total.addingReportingOverflow(amount); if sum.overflow { valid = false; break }; total = sum.partialValue
          }
          if valid { clients.append(GPUClient(id: clientID, pid: pid, time: total)) }
        }
      }
    }
    return (device, clients)
  }
  private func registryID(_ entry: io_registry_entry_t) -> UInt64? {
    var id: UInt64 = 0
    return IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS ? id : nil
  }
  private func readMemory() -> [String: Any] {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &stats) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
    let page = UInt64(vm_kernel_page_size)
    let active = result == KERN_SUCCESS ? UInt64(stats.active_count) * page : 0
    let wired = result == KERN_SUCCESS ? UInt64(stats.wire_count) * page : 0
    let compressed = result == KERN_SUCCESS ? UInt64(stats.compressor_page_count) * page : 0
    return ["total": ProcessInfo.processInfo.physicalMemory, "used": active + wired + compressed,
            "active": active, "wired": wired, "compressed": compressed]
  }
  private func readProcesses(rates: [Int32: Double]) -> [[String: Any]] {
    let capacity = 4096; var pids = [pid_t](repeating: 0, count: capacity)
    let found = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size))
    guard found > 0 else { return [] }
    var rows: [[String: Any]] = []
    for raw in pids.prefix(min(Int(found), capacity)) {
      let pid = Int32(raw); if pid <= 0 { continue }
      var info = proc_taskinfo()
      guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size)) > 0 else { continue }
      var path = [CChar](repeating: 0, count: 4096)
      let length = proc_pidpath(pid, &path, UInt32(path.count))
      let name = length > 0 ? URL(fileURLWithPath: String(cString: path)).lastPathComponent : "PID " + String(pid)
      rows.append(["pid": pid, "name": name, "gpuPercent": rates[pid] as Any? ?? NSNull(),
                   "memory": info.pti_resident_size, "threads": info.pti_threadnum])
    }
    return rows.sorted { (($0["gpuPercent"] as? Double) ?? -1) > (($1["gpuPercent"] as? Double) ?? -1) }
  }
}

private final class LocalHTTPServer {
  private let queue = DispatchQueue(label: "it.tornil.gpu-monitor.http")
  private let collector: SnapshotCollector
  private var listener: NWListener?
  init(collector: SnapshotCollector) { self.collector = collector }
  func start() throws {
    let port = NWEndpoint.Port(rawValue: 47831)!
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host("127.0.0.1"), port: port)
    let server = try NWListener(using: params, on: port)
    server.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
    server.start(queue: queue); listener = server
  }
  private func handle(_ connection: NWConnection) {
    connection.start(queue: queue)
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
      guard let self, let data, let request = String(data: data, encoding: .utf8) else { connection.cancel(); return }
      self.respond(request, on: connection)
    }
  }
  private func respond(_ request: String, on connection: NWConnection) {
    let lines = request.components(separatedBy: "\r\n")
    let parts = (lines.first ?? "").split(separator: " ")
    let method = parts.first.map(String.init) ?? ""; let path = parts.dropFirst().first.map(String.init) ?? ""
    var headers: [String: String] = [:]
    for line in lines.dropFirst() { if let i = line.firstIndex(of: ":") { headers[String(line[..<i]).lowercased()] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
    let origin = headers["origin"] ?? ""
    guard allowedOrigins.contains(origin) else { send(403, Data("{\"error\":\"origin_not_allowed\"}".utf8), nil, connection); return }
    if method == "OPTIONS" { send(204, Data(), origin, connection); return }
    guard method == "GET" else { send(405, Data("{\"error\":\"method_not_allowed\"}".utf8), origin, connection); return }
    let payload: [String: Any]
    if path == "/health" { payload = ["ok": true, "protocol": 1, "name": "GPU Monitor Desktop"] }
    else if path == "/api/v1/snapshot" { payload = collector.snapshot() }
    else { send(404, Data("{\"error\":\"not_found\"}".utf8), origin, connection); return }
    let body = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
    send(200, body, origin, connection)
  }
  private func send(_ status: Int, _ body: Data, _ origin: String?, _ connection: NWConnection) {
    let reason = [200:"OK",204:"No Content",403:"Forbidden",404:"Not Found",405:"Method Not Allowed"][status] ?? "Error"
    var headers = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n"
    if let origin { headers += "Access-Control-Allow-Origin: \(origin)\r\nVary: Origin\r\nAccess-Control-Allow-Methods: GET, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\nAccess-Control-Allow-Private-Network: true\r\n" }
    headers += "\r\n"; var response = Data(headers.utf8); response.append(body)
    connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
  }
}

private struct Sample: Identifiable {
  let id = UUID(); let date: Date; let gpu: Double?
}
@MainActor private final class MonitorModel: ObservableObject {
  @Published var snapshot: [String: Any] = [:]
  @Published var history: [Sample] = []
  @Published var status = "Inizializzazione"
  private let collector = SnapshotCollector()
  private var server: LocalHTTPServer?
  private var task: Task<Void, Never>?
  init() {
    do { let local = LocalHTTPServer(collector: collector); try local.start(); server = local; status = "Monitoraggio attivo" }
    catch { status = "Servizio locale non disponibile" }
    task = Task { [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        let value = collector.snapshot(); snapshot = value
        let gpu = ((value["device"] as? [String: Any])?["utilization"] as? NSNumber)?.doubleValue
        history.append(Sample(date: Date(), gpu: gpu))
        if history.count > 120 { history.removeFirst(history.count - 120) }
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }
  deinit { task?.cancel() }
  var device: [String: Any] { snapshot["device"] as? [String: Any] ?? [:] }
  var memory: [String: Any] { snapshot["memory"] as? [String: Any] ?? [:] }
  var processes: [[String: Any]] { snapshot["processes"] as? [[String: Any]] ?? [] }
  var gpu: Double? { (device["utilization"] as? NSNumber)?.doubleValue }
  var renderer: Double? { (device["renderer"] as? NSNumber)?.doubleValue }
  var tiler: Double? { (device["tiler"] as? NSNumber)?.doubleValue }
}
private func bytes(_ value: Any?) -> String {
  guard let number = value as? NSNumber else { return "—" }
  return ByteCountFormatter.string(fromByteCount: number.int64Value, countStyle: .memory)
}
private func number(_ value: Double?) -> String { value.map { String(format: "%.0f", $0) } ?? "—" }

private struct StatTile: View {
  let title: String; let value: String; let unit: String; let tint: Color; var progress: Double? = nil
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary); Spacer(); Circle().fill(tint).frame(width: 7, height: 7) }
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(value).font(.system(size: 34, weight: .medium, design: .rounded)).monospacedDigit().contentTransition(.numericText())
        Text(unit).font(.system(size: 13)).foregroundStyle(.secondary)
      }
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.07))
          if let progress { Capsule().fill(tint.gradient).frame(width: geo.size.width * min(1, max(0, progress / 100))) }
        }
      }.frame(height: 5)
    }
    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
    .background(.background.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.06)))
  }
}
private struct GPUChart: View {
  let samples: [Sample]
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        VStack(alignment: .leading, spacing: 3) {
          Text("Cronologia utilizzo GPU").font(.system(size: 15, weight: .semibold))
          Text("Ultimi 2 minuti · campionamento 1 secondo").font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        Label("LIVE", systemImage: "waveform.path").font(.system(size: 10, weight: .bold)).foregroundStyle(.green)
      }
      Chart(samples) { point in
        if let value = point.gpu {
          AreaMark(x: .value("Ora", point.date), y: .value("GPU", value))
            .foregroundStyle(LinearGradient(colors: [.cyan.opacity(0.30), .cyan.opacity(0.015)], startPoint: .top, endPoint: .bottom))
          LineMark(x: .value("Ora", point.date), y: .value("GPU", value))
            .foregroundStyle(.cyan).lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }
      }
      .chartYScale(domain: 0...100).chartYAxis { AxisMarks(position: .leading, values: [0,25,50,75,100]) { value in AxisGridLine().foregroundStyle(.secondary.opacity(0.15)); AxisValueLabel().foregroundStyle(.secondary) } }
      .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { AxisGridLine().foregroundStyle(.secondary.opacity(0.1)); AxisValueLabel().foregroundStyle(.secondary) } }
      .frame(height: 190)
    }
    .padding(18).background(.background.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.06)))
  }
}
private struct MemoryPanel: View {
  let memory: [String: Any]; let device: [String: Any]
  private var total: Double { (memory["total"] as? NSNumber)?.doubleValue ?? 0 }
  private var used: Double { (memory["used"] as? NSNumber)?.doubleValue ?? 0 }
  private func fraction(_ key: String) -> Double { guard total > 0, let v = memory[key] as? NSNumber else { return 0 }; return min(1, v.doubleValue / total) }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack { Text("Memoria unificata").font(.system(size: 15, weight: .semibold)); Spacer(); Image(systemName: "memorychip").foregroundStyle(.secondary) }
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text(bytes(memory["used"])).font(.system(size: 29, weight: .medium, design: .rounded)).monospacedDigit()
        Text("di \(bytes(memory["total"]))").font(.caption).foregroundStyle(.secondary)
      }
      GeometryReader { geo in
        HStack(spacing: 2) {
          RoundedRectangle(cornerRadius: 4).fill(Color.cyan).frame(width: geo.size.width * fraction("active"))
          RoundedRectangle(cornerRadius: 4).fill(Color.blue).frame(width: geo.size.width * fraction("wired"))
          RoundedRectangle(cornerRadius: 4).fill(Color.purple).frame(width: geo.size.width * fraction("compressed"))
          Spacer(minLength: 0)
        }
      }.frame(height: 10)
      memoryLegend("Attiva", color: .cyan, value: memory["active"])
      memoryLegend("Wired", color: .blue, value: memory["wired"])
      memoryLegend("Compressa", color: .purple, value: memory["compressed"])
      Divider()
      Text("Memoria attribuita alla GPU").font(.system(size: 13, weight: .semibold))
      memoryLine("In uso", device["memoryUsed"])
      memoryLine("Allocata", device["memoryAllocated"])
      Text("Apple Silicon usa memoria unificata: la GPU condivide la RAM fisica con CPU e sistema, non dispone di VRAM separata.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
    .background(.background.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.06)))
  }
  private func memoryLegend(_ title: String, color: Color, value: Any?) -> some View {
    HStack(spacing: 8) { Circle().fill(color).frame(width: 7,height: 7); Text(title).font(.caption).foregroundStyle(.secondary); Spacer(); Text(bytes(value)).font(.system(size: 12, weight: .medium, design: .monospaced)) }
  }
  private func memoryLine(_ title: String, _ value: Any?) -> some View {
    HStack { Text(title).font(.caption).foregroundStyle(.secondary); Spacer(); Text(bytes(value)).font(.system(size: 12, weight: .medium, design: .monospaced)) }
  }
}
private struct ProcessTable: View {
  let processes: [[String: Any]]
  @State private var query = ""
  private var filtered: [[String: Any]] { processes.filter { ($0["name"] as? String ?? "").localizedCaseInsensitiveContains(query) || query.isEmpty } }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack { Text("Processi").font(.system(size: 15, weight: .semibold)); Text("\(filtered.count)").font(.caption).foregroundStyle(.secondary); Spacer(); Image(systemName: "magnifyingglass").foregroundStyle(.secondary); TextField("Cerca", text: $query).textFieldStyle(.plain).frame(width: 150) }
      HStack {
        Text("NOME PROCESSO").frame(maxWidth: .infinity, alignment: .leading)
        Text("PID").frame(width: 70, alignment: .trailing)
        Text("UTILIZZO GPU").frame(width: 120, alignment: .trailing)
        Text("MEMORIA RAM").frame(width: 120, alignment: .trailing)
        Text("THREAD").frame(width: 65, alignment: .trailing)
      }.font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
      Divider()
      ForEach(Array(filtered.prefix(12).enumerated()), id: \.offset) { _, item in
        HStack(spacing: 8) {
          Image(systemName: "app.fill").foregroundStyle(.secondary).frame(width: 18)
          Text(item["name"] as? String ?? "Processo").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
          Text(String(describing: item["pid"] ?? "—")).frame(width: 70, alignment: .trailing)
          Text((item["gpuPercent"] as? NSNumber).map { String(format: "%.1f%%", $0.doubleValue) } ?? "—").foregroundStyle(.cyan).frame(width: 120, alignment: .trailing)
          Text(bytes(item["memory"])).frame(width: 120, alignment: .trailing)
          Text(String(describing: item["threads"] ?? "—")).frame(width: 65, alignment: .trailing)
        }.font(.system(size: 11, design: .monospaced)).padding(.vertical, 4)
      }
      if filtered.isEmpty { Text("Nessun processo trovato").font(.caption).foregroundStyle(.secondary) }
    }
    .padding(18).background(.background.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.06)))
  }
}
private struct DashboardView: View {
  @ObservedObject var model: MonitorModel
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Image(systemName: "waveform.path.ecg.rectangle").font(.system(size: 25, weight: .medium)).foregroundStyle(.cyan)
        VStack(alignment: .leading, spacing: 2) {
          Text("Monitoraggio GPU").font(.system(size: 19, weight: .semibold))
          Text(model.device["name"] as? String ?? "Apple Silicon").font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        HStack(spacing: 7) { Circle().fill(model.status == "Monitoraggio attivo" ? .green : .orange).frame(width: 7,height: 7); Text(model.status).font(.caption).foregroundStyle(.secondary) }
        Divider().frame(height: 24)
        Text(Date.now, format: .dateTime.hour().minute().second()).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
      }.padding(.horizontal, 24).padding(.vertical, 18)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack {
            VStack(alignment: .leading, spacing: 3) {
              Text("GPU").font(.system(size: 26, weight: .bold))
              Text("Prestazioni e memoria in tempo reale").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Label("Aggiornamento automatico · 1 s", systemImage: "arrow.clockwise").font(.caption).foregroundStyle(.secondary)
          }.padding(.top, 5)
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            StatTile(title: "UTILIZZO GPU", value: number(model.gpu), unit: "%", tint: .cyan, progress: model.gpu)
            StatTile(title: "RENDERER", value: number(model.renderer), unit: "%", tint: .blue, progress: model.renderer)
            StatTile(title: "TILER", value: number(model.tiler), unit: "%", tint: .purple, progress: model.tiler)
            StatTile(title: "MEMORIA GPU IN USO", value: bytes(model.device["memoryUsed"]), unit: "", tint: .mint)
          }
          HStack(alignment: .top, spacing: 14) {
            GPUChart(samples: model.history).frame(maxWidth: .infinity)
            MemoryPanel(memory: model.memory, device: model.device).frame(width: 310)
          }
          ProcessTable(processes: model.processes)
          HStack {
            Label("Dati elaborati esclusivamente su questo Mac", systemImage: "lock.shield").font(.system(size: 10)).foregroundStyle(.tertiary)
            Spacer()
            Text("GPU Monitor · Tornil").font(.system(size: 10)).foregroundStyle(.tertiary)
          }.padding(.horizontal, 3).padding(.bottom, 4)
        }.padding(22)
      }
    }
    .frame(minWidth: 1050, minHeight: 760)
    .background(Color(nsColor: .windowBackgroundColor))
  }
}
private struct MenuPanel: View {
  @ObservedObject var model: MonitorModel
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("GPU Monitor", systemImage: "memorychip").font(.headline)
      Text(model.status).font(.caption).foregroundStyle(.secondary)
      Button("Apri dashboard") { openWindow(id: "main") }
      Divider()
      Button("Esci") { NSApplication.shared.terminate(nil) }
    }.padding(14).frame(width: 250)
  }
}
@main struct TornilGPUMonitorApp: App {
  @StateObject private var model = MonitorModel()
  var body: some Scene {
    WindowGroup(id: "main") { DashboardView(model: model).preferredColorScheme(.dark) }
      .defaultSize(width: 1280, height: 900)
    MenuBarExtra { MenuPanel(model: model) } label: { Label("GPU Monitor", systemImage: "memorychip") }
      .menuBarExtraStyle(.window)
  }
}
