import Foundation

// The disk total is authoritative. A second reading may explain a subset of
// the difference but never increases disk usage or creates removal candidates.
struct SpaceAccounting {
    let measured: Int64
    let other: Int64
    let gap: Int64
    let additions: [String: Int64]
    var supplemental: Int64 { additions.values.reduce(0, +) }
    var excluded: Int64 { max(0, gap - supplemental) }

    init(used: Int64, volume: VolumeUsage?, entries: [Entry], denied: Set<String>,
         audit: StorageAudit?, device: dev_t?, now: Date = Date()) {
        measured = entries.reduce(0) { $0 + $1.bytes }
        other = volume?.outsideData ?? 0
        gap = (volume?.data ?? used) - measured
        guard gap > 0, let volume, let device, let audit,
              audit.valid(for:volume, device:device, now:now),
              let totals = audit.systemSizes else { additions = [:]; return }

        var extra = [String:Int64]()
        var available = gap
        for root in StorageAudit.systemRoots + StorageAudit.hiddenRoots {
            guard let label = StorageAudit.roots[root],
                  let entry = entries.first(where: { $0.path == root }),
                  entry.complete, entry.excludedPaths.contains(where:denied.contains),
                  let count = totals[label], count > entry.bytes else { continue }
            // Only use a wholly excluded hidden root. Its subtotal cannot also
            // be part of a parent in the standard scan.
            if StorageAudit.hiddenRoots.contains(root) && !denied.contains(root) { continue }
            let base = audit.buckets[label] ?? (denied.contains(root) ? 0 : nil)
            guard let base, base >= 0, count > base else { continue }
            // Use the smaller difference if the underlying data has changed.
            let delta = count - max(entry.bytes,base)
            guard delta <= available else { additions = [:]; return }
            extra[label] = delta
            available -= delta
        }
        additions = extra
    }
}

enum SystemCheck {
    // No path, filter, filename or other text from an app, report, or user
    // is interpolated into the command. Only system du runs with elevation.
    static let command = "/usr/bin/du -skx /private /Library /System/Volumes/Data/System /System/Volumes/Data/.Spotlight-V100 /System/Volumes/Data/.DocumentRevisions-V100 /System/Volumes/Data/.fseventsd 2>/dev/null || echo PARTIAL"
    static let script = "do shell script \"" + command + "\" with administrator privileges without altering line endings"

    enum Result {
        case measured([String:Int64], partial:Bool)
        case cancelled
        case failed
    }

    static func parse(_ output:String) -> Result {
        let lines = output.components(separatedBy:.newlines).filter { !$0.isEmpty }
        let partial = lines.last == "PARTIAL"
        let rows = partial ? Array(lines.dropLast()) : lines
        guard let values = StorageAudit.parseSystemSizes(rows.joined(separator:"\n")),
              partial || values.count == StorageAudit.systemRoots.count + StorageAudit.hiddenRoots.count else { return .failed }
        return .measured(values,partial:partial)
    }

    static func request() -> Result {
        let proc = Process(), output = Pipe(), error = Pipe()
        proc.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
        proc.arguments = ["-e",script]
        proc.standardOutput = output
        proc.standardError = error
        do {
            try proc.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationReason == .exit, proc.terminationStatus == 0 else {
                let message = String(decoding:error.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
                return message.contains("(-128)") ? .cancelled : .failed
            }
            return parse(String(decoding:data,as:UTF8.self))
        } catch { return .failed }
    }
}

extension SpaceModel {
    var visibleEntries: [Entry] { sorted.filter { !$0.excluded } }

    func accounting(at date:Date) -> SpaceAccounting {
        SpaceAccounting(used:used,volume:volumes,entries:entries,denied:deniedPaths,
                        audit:incomplete == 0 ? audit : nil,device:FileStamp.read(dataRoot)?.volume,now:date)
    }

    func checkSystem() {
        guard !checkingSystem, !scanning, !deleting, let report = StorageAudit.capture(self) else { return }
        checkingSystem = true
        systemNote = ""
        let snapshot = report
        DispatchQueue.global(qos:.utility).async {
            let result = SystemCheck.request()
            DispatchQueue.main.async {
                defer { self.checkingSystem = false }
                switch result {
                case .cancelled: self.systemNote = "인증을 취소했어요. 기존 조사 결과를 유지합니다."
                case .failed: self.systemNote = "시스템 폴더의 용량을 확인하지 못해 기존 결과를 유지합니다."
                case let .measured(sizes, partial):
                    var updated = snapshot
                    updated.systemSizes = sizes
                    updated.systemMeasuredAt = Date().timeIntervalSince1970
                    updated.systemPartial = partial
                    guard let volume = self.volumes, let device = FileStamp.read(dataRoot)?.volume,
                          updated.valid(for:volume,device:device) else {
                        self.systemNote = "디스크 또는 조사 시점이 달라져 비교에서 제외했어요."
                        return
                    }
                    self.audit = updated
                    self.systemNote = (try? updated.save()) == nil ? "이번 조사에만 적용했어요. 비교 기록을 저장하지 못했습니다." : ""
                }
            }
        }
    }
}
