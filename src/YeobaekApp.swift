import SwiftUI
import AppKit

struct Card<Content:View>: View {
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment:.leading,spacing:16) { content }.padding(24).frame(maxWidth:.infinity,alignment:.leading).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:20)).overlay(RoundedRectangle(cornerRadius:20).stroke(ink.opacity(0.08))) }
}
struct ContentView: View {
    @StateObject var m = SpaceModel()
    var body: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:30) {
                HStack(spacing:10) { Image(systemName:"circle.hexagongrid.fill").font(.system(size:27)).foregroundStyle(accent); Text("여백").font(.system(size:26,weight:.bold)) }.padding(.top,22)
                Text("내 Mac을 가볍게").font(.system(size:12)).foregroundStyle(muted).padding(.top,-22)
                VStack(spacing:8) {
                    nav("저장 공간", "chart.pie", 0)
                    nav("파일 정리", "folder", 1)
                    nav("앱 정리", "square.grid.2x2", 2)
                    nav("잔여 파일", "doc.text.magnifyingglass", 3)
                }
                Spacer()
                VStack(alignment:.leading,spacing:10) {
                    Image(systemName:"externaldrive").font(.title2)
                    Text("이 Mac의 저장 공간").font(.system(size:12,weight:.medium))
                    ProgressView(value:m.total > 0 ? Double(m.used)/Double(m.total) : 0).tint(accent)
                    Text("\(size(m.free)) 여유").font(.system(size:12)).foregroundStyle(muted)
                }.padding(16).background(Color(nsColor:.controlBackgroundColor).opacity(0.85),in:RoundedRectangle(cornerRadius:14))
                Text("파일 정보는 이 Mac에서만 처리해요.").font(.system(size:10)).foregroundStyle(muted)
            }.padding(22).frame(width:216).background(Color(nsColor:.underPageBackgroundColor))
            VStack(alignment:.leading,spacing:0) {
                HStack {
                    VStack(alignment:.leading,spacing:6) {
                        Text(["어디에 공간을 쓰고 있을까요?","파일과 폴더를 정리하세요","사용하지 않는 앱을 정리하세요","남아 있는 앱 데이터를 확인하세요"][m.page]).font(.system(size:27,weight:.bold))
                        Text(m.page == 0 ? "용량이 큰 항목부터, 이해하기 쉽게." : m.page == 1 ? "큰 항목부터 확인하고 필요한 것만 남겨보세요." : m.page == 2 ? "앱 본체와 관련 파일을 확인한 뒤 휴지통으로 옮겨요." : "남은 데이터는 선택한 항목만 휴지통으로 이동해요.").font(.system(size:13)).foregroundStyle(muted)
                    }
                    Spacer()
                    Button { m.scan() } label: { Label(m.scanning ? "조사 중" : "재조사",systemImage:"arrow.clockwise").padding(7) }.disabled(m.scanning || m.loadingApps || m.deleting || m.checkingSystem)
                }.padding(30)
                ScrollView {
                    VStack(alignment:.leading,spacing:20) {
                        if m.page == 0 { overview }
                        else if m.page == 1 { explorer }
                        else if m.page == 2 { applications }
                        else { remnants }
                    }.padding(.horizontal,30).padding(.bottom,30)
                }
                HStack(spacing:8) {
                    if m.scanning || m.loadingApps || m.detailBusy { ProgressView().controlSize(.small) }
                    else { Image(systemName:m.incomplete > 0 ? "exclamationmark.circle" : "checkmark.circle").foregroundStyle(m.incomplete > 0 ? Color.orange : Color.green) }
                    Text(m.loadingApps && !m.scanning ? "설치된 앱 확인 중" : m.status).font(.system(size:11)).lineLimit(1).truncationMode(.middle); Spacer()
                    Text("휴지통은 자동으로 비우지 않아요").font(.system(size:11))
                }.foregroundStyle(muted).padding(.horizontal,30).padding(.vertical,12)
            }.background(Color(nsColor:.windowBackgroundColor))
        }.foregroundStyle(ink).frame(minWidth:1000,minHeight:720)
        .onAppear { m.scan() }
        .sheet(item:$m.review) { plan in removal(plan) }
        .alert("보호된 항목",isPresented:Binding(get:{ !m.notice.isEmpty },set:{ if !$0 { m.notice = "" } })) { Button("확인") { m.notice = "" } } message: { Text(m.notice) }
    }
    func nav(_ title:String,_ icon:String,_ index:Int) -> some View {
        Button { m.page = index } label: {
            HStack(spacing:12) { Image(systemName:icon).frame(width:20); Text(title).font(.system(size:14,weight:.semibold)); Spacer() }.padding(13).foregroundStyle(m.page == index ? accent : muted).background(m.page == index ? Color(nsColor:.controlBackgroundColor) : Color.clear,in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain)
    }
    var overview: some View {
        VStack(spacing:20) {
            HStack {
                Label("전체 범위 자동 조사",systemImage:"checkmark.shield").font(.system(size:13,weight:.semibold))
                Text("읽을 수 있는 항목을 시간 제한 없이 확인해요.").font(.system(size:12)).foregroundStyle(muted)
                Spacer()
                Button("권한 설정 열기") { m.openPermissions() }
                    .help("개인 폴더가 빠졌다면 전체 디스크 접근 권한에서 여백을 허용하고 다시 실행하세요.")
            }
            Card {
                HStack(spacing:36) {
                    ZStack {
                        Circle().stroke(accent.opacity(0.10),lineWidth:18)
                        Circle().trim(from:0,to:m.total > 0 ? CGFloat(m.used)/CGFloat(m.total) : 0).stroke(accent,style:StrokeStyle(lineWidth:18,lineCap:.round)).rotationEffect(.degrees(-90))
                        VStack(spacing:4) { Text(m.total > 0 ? "\(Int((Double(m.used)/Double(m.total)*100).rounded()))%" : "—").font(.system(size:38,weight:.bold,design:.rounded)); Text("사용 중").font(.system(size:12)).foregroundStyle(muted) }
                    }.frame(width:150,height:150).padding(10)
                    VStack(alignment:.leading,spacing:14) {
                        Text("이 Mac의 저장 공간").font(.system(size:21,weight:.semibold))
                        HStack(spacing:34) { metric("사용 공간",size(m.used),accent); metric("여유 공간",size(m.free),colors[1]); metric("전체 공간",size(m.total),ink) }
                        Text("파일 시스템 기준 · macOS 저장 공간 화면과 계산 방식이 다를 수 있어요.").font(.system(size:11)).foregroundStyle(muted)
                    }; Spacer()
                }
            }
            usageBreakdown
            Card {
                HStack { Text("공간을 많이 쓰는 곳").font(.system(size:18,weight:.bold)); Spacer(); Text(m.scanning ? "조사 결과가 차례로 표시돼요" : "클릭해서 자세히 보기").font(.system(size:12)).foregroundStyle(muted) }
                if m.incomplete > 0 { Label("읽기 오류가 발생한 항목 \(m.incomplete)개 · 표시된 용량보다 실제 사용량이 클 수 있어요.",systemImage:"exclamationmark.circle").font(.system(size:12)).foregroundStyle(.orange) }
                if m.visibleEntries.isEmpty { empty(m.scanning ? "폴더의 실제 용량을 조사하고 있어요." : "확인된 항목이 없습니다.") }
                else {
                    let sorted = m.visibleEntries
                    let top = Array(sorted.prefix(6))
                    GeometryReader { geo in
                        HStack(spacing:2) {
                            ForEach(Array(top.enumerated()),id:\.element.id) { i,e in
                                RoundedRectangle(cornerRadius:4).fill(colors[i % colors.count]).frame(width:max(0,(geo.size.width - CGFloat(max(0,top.count-1))*2) * CGFloat(e.bytes)/CGFloat(max(1,top.reduce(Int64(0)) { $0 + $1.bytes }))))
                            }
                        }
                    }.frame(height:16)
                    HStack(spacing:8) {
                        ForEach(Array(top.enumerated()),id:\.element.id) { i,e in
                            Button { m.explore(e.path) } label: {
                                VStack(alignment:.leading,spacing:12) { Image(systemName:icon(e)).font(.title2); Spacer(minLength:4); Text(display(e)).font(.system(size:13,weight:.semibold)).lineLimit(1); Text(e.bytes == 0 && !e.complete ? "미확인" : size(e.bytes) + (e.complete ? "" : "+")).font(.system(size:19,weight:.bold,design:.rounded)) }.frame(maxWidth:.infinity,alignment:.leading).padding(16).frame(height:140).foregroundStyle(.white).background(colors[i % colors.count],in:RoundedRectangle(cornerRadius:14))
                            }.buttonStyle(.plain)
                        }
                    }
                    Text("막대는 상위 6개끼리의 비율이며 전체 사용량 비율이 아닙니다. 아래 목록에는 읽을 수 있는 항목 \(sorted.count)개를 표시합니다.").font(.system(size:11)).foregroundStyle(muted)
                    ForEach(Array(sorted.enumerated()),id:\.element.id) { i,e in row(e,index:i,maxBytes:sorted.first?.bytes ?? 1) { m.explore(e.path) } }
                }
            }
            Card {
                HStack {
                    Text("개인 폴더 살펴보기").font(.system(size:14,weight:.semibold))
                    Spacer()
                    Button("다운로드") { m.explore(home + "/Downloads") }
                    Button("데스크탑") { m.explore(home + "/Desktop") }
                    Button("문서") { m.explore(home + "/Documents") }
                }
                Text("접근을 허용한 개인 폴더를 자세히 확인할 수 있습니다.").font(.system(size:11)).foregroundStyle(muted)
            }
        }
    }
    var usageBreakdown: some View {
        TimelineView(.periodic(from:.now,by:30)) { time in
            Card {
                HStack {
                    Text("사용 공간 구성").font(.system(size:18,weight:.bold))
                    Spacer()
                    Text(m.scanning ? "조사 중" : "전체 사용량 " + size(m.used)).font(.callout).foregroundStyle(muted)
                }
                if m.scanning {
                    HStack(spacing:28) {
                        segment("확인한 폴더",m.measuredBytes,accent)
                        if let usage = m.volumes { segment("macOS·기타 볼륨",usage.outsideData,colors[1]) }
                    }
                    if !m.pendingRoots.isEmpty {
                        Text("확인 중 · " + m.pendingNames).font(.callout).foregroundStyle(muted)
                    }
                } else {
                    let totals = m.accounting(at:time.date)
                    spaceSegments(totals)
                    HStack {
                        Label("정리에서 제외",systemImage:"lock.fill").font(.callout.bold())
                        Text("시스템 영역과 확인하지 못한 공간은 이동할 수 없어요.").font(.caption).foregroundStyle(muted)
                        Spacer()
                        if m.checkingSystem { ProgressView().controlSize(.small) }
                        Button(m.checkingSystem ? "측정 중" : "시스템 용량 확인") { m.checkSystem() }
                            .disabled(m.checkingSystem || m.incomplete > 0 || m.volumes == nil || m.deleting)
                            .help("Mac 관리자 인증 후 고정된 시스템 폴더 6곳의 용량만 읽습니다.")
                    }
                    if !m.systemNote.isEmpty { Text(m.systemNote).font(.callout).foregroundStyle(muted) }
                    DisclosureGroup("제외한 공간과 계산 기준") {
                        VStack(alignment:.leading,spacing:9) {
                            Text("전체 사용량에서 확인한 폴더와 별도 볼륨을 뺀 차이입니다. 접근 제한, 다른 사용자, 파일 시스템의 계산 차이가 섞일 수 있어요.").fixedSize(horizontal:false,vertical:true)
                            if m.volumes == nil { Text("볼륨 정보를 읽지 못해 macOS 사용량도 차이에 포함돼요.") }
                            if let volumes = m.volumes {
                                ForEach(volumes.other.keys.sorted(),id:\.self) { name in
                                    HStack { Text(name); Spacer(); Text(size(volumes.other[name,default:0])) }
                                }
                            }
                            HStack {
                                Text("데이터 볼륨 스냅샷")
                                Spacer()
                                Text(m.snapshotCount.map { "\($0)개" } ?? "확인 불가")
                            }
                            if let report = m.audit, let volume = m.volumes, let device = FileStamp.read(dataRoot)?.volume,
                               report.valid(for:volume,device:device,now:time.date) {
                                comparison(report)
                            }
                            Text("시스템 용량 확인은 선택 사항이에요. 관리자 인증 후 시스템 폴더 여섯 곳을 읽고 최근 1시간 이내의 결과만 비교합니다. 제한이 남거나 합계가 맞지 않으면 해당 차이를 정리에서 제외해요.")
                            Button("최근 비교 기록 불러오기") { m.reloadAudit(); m.auditMissing = m.audit == nil }
                                .disabled(m.checkingSystem)
                            if m.auditMissing { Text("사용할 수 있는 최근 비교 기록이 없어요.") }
                        }.padding(.top,8).font(.callout).foregroundStyle(muted)
                    }.font(.callout)
                    excludedPaths
                }
            }
        }
    }
    @ViewBuilder func spaceSegments(_ totals:SpaceAccounting) -> some View {
        if totals.gap >= 0 && m.used > 0 {
            GeometryReader { geo in
                HStack(spacing:0) {
                    accent.frame(width:geo.size.width * CGFloat(totals.measured) / CGFloat(m.used))
                    colors[1].frame(width:geo.size.width * CGFloat(totals.other) / CGFloat(m.used))
                    colors[3].frame(width:geo.size.width * CGFloat(totals.supplemental) / CGFloat(m.used))
                    Color.gray.opacity(0.55).frame(width:geo.size.width * CGFloat(totals.excluded) / CGFloat(m.used))
                }.clipShape(Capsule())
            }.frame(height:13)
        }
        HStack(spacing:22) {
            segment("확인한 폴더",totals.measured,accent)
            if m.volumes != nil { segment("macOS·기타 볼륨",totals.other,colors[1]) }
            if totals.supplemental > 0 { segment("시스템 추가 추정",totals.supplemental,colors[3]) }
            segment(totals.gap < 0 ? "폴더 합계 초과분" : "정리 제외 · 원인 미확인",totals.gap < 0 ? -totals.gap : totals.excluded,.gray)
            Spacer(minLength:0)
        }
        if totals.gap < 0 {
            Text("공유 블록과 조사 중 변경으로 폴더 합계가 사용량보다 클 수 있어요.").font(.caption).foregroundStyle(muted)
        } else if totals.supplemental > 0 {
            Text("시스템 추가 추정치는 읽기 제한이 있었던 폴더의 측정 차이예요. 측정 시점에 따라 달라집니다.").font(.caption).foregroundStyle(muted)
        }
    }

    @ViewBuilder var excludedPaths: some View {
        let paths = m.excludedPaths
        if !paths.isEmpty {
            DisclosureGroup("건너뛴 경로 \(paths.count)개") {
                Text("접근 거부 \(m.deniedPaths.count)개 · 다른 볼륨 또는 경로 변경 \(paths.count - m.deniedPaths.count)개")
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,5)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:6) {
                        ForEach(paths,id:\.self) { path in
                            Text((m.deniedPaths.contains(path) ? "접근 거부  " : "조사 제외  ") + path.replacingOccurrences(of:home,with:"~"))
                                .font(.system(size:11,design:.monospaced)).textSelection(.enabled)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(height:140)
            }.font(.callout).foregroundStyle(muted)
        }
    }
    func segment(_ title:String,_ bytes:Int64,_ color:Color) -> some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:6) { Circle().fill(color).frame(width:9,height:9); Text(title).font(.system(size:12)) }
            Text(size(bytes)).font(.system(size:19,weight:.bold,design:.rounded))
        }
    }
    func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.directoryURL = URL(fileURLWithPath:home + "/Downloads")
        panel.prompt = "정리 검토"
        panel.message = "다운로드, 데스크탑, 문서, 사진, 음악, 동영상 폴더 안에서 선택하세요."
        if panel.runModal() == .OK { m.prepareFiles(panel.urls.map(\.path)) }
    }
    var explorer: some View {
        VStack(spacing:18) {
            Card {
                HStack {
                    Label("파일과 폴더 정리",systemImage:"folder").font(.headline)
                    Spacer()
                    Button("파일 선택…") { pickFiles() }
                    Button("선택 검토 (\(m.fileSelection.count))") { m.prepareFiles(Array(m.fileSelection)) }
                        .buttonStyle(.borderedProminent).tint(accent).disabled(m.fileSelection.isEmpty || m.detailBusy)
                }
                Text("개인 폴더에서 항목을 선택하면 이동 전에 경로와 용량을 확인할 수 있어요.").font(.callout).foregroundStyle(muted)
                HStack {
                    ForEach([("Downloads","다운로드"),("Desktop","데스크탑"),("Documents","문서"),("Pictures","사진"),("Music","음악"),("Movies","동영상")],id:\.0) { item in
                        Button(item.1) { m.explore(home + "/" + item.0) }
                    }
                }
            }
            Card {
                HStack {
                    Button { m.explore((m.folder as NSString).deletingLastPathComponent) } label: { Image(systemName:"arrow.up") }.disabled(m.folder.isEmpty || m.folder == "/").help("상위 폴더")
                    Text(m.folder.isEmpty ? "폴더를 선택하세요" : m.folder.replacingOccurrences(of:home,with:"~")).font(.system(size:13,design:.monospaced)).textSelection(.enabled)
                    Spacer()
                    if !m.folder.isEmpty {
                        TextField("항목 검색",text:$m.detailSearch).textFieldStyle(.roundedBorder).frame(width:160)
                        Button(m.detailSortByName ? "이름순" : "용량순") { m.detailSortByName.toggle() }
                            .help("정렬 기준 전환")
                        Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:m.folder)]) }
                    }
                }
                if m.detailBusy { Label("폴더별 용량을 계산하고 있어요…",systemImage:"hourglass").foregroundStyle(muted) }
                if m.detailIncomplete > 0 { Text("일부 항목에서 예상하지 못한 읽기 오류가 발생했습니다.").foregroundStyle(.orange).font(.caption) }
                let sorted = m.filteredDetail
                let maxBytes = sorted.map(\.bytes).max() ?? 1
                LazyVStack(spacing:12) {
                    ForEach(Array(sorted.enumerated()),id:\.element.id) { i,e in
                        HStack {
                            if m.cleanup.personalPath(e.path) && e.complete && e.excludedPaths.isEmpty {
                                Toggle(e.name,isOn:choice($m.fileSelection,e.path)).labelsHidden().toggleStyle(.checkbox)
                            }
                            row(e,index:i,maxBytes:maxBytes) {
                                var dir: ObjCBool = false
                                if FileManager.default.fileExists(atPath:e.path,isDirectory:&dir), dir.boolValue, !NSWorkspace.shared.isFilePackage(atPath:e.path) { m.explore(e.path) }
                                else { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:e.path)]) }
                            }
                        }
                    }
                }
                if sorted.isEmpty && !m.detailBusy { empty(m.detailSearch.isEmpty ? "위에서 폴더를 선택하세요. 비어 있거나 접근할 수 없는 폴더에는 항목이 표시되지 않아요." : "검색 조건에 맞는 항목이 없습니다.") }
            }
        }
    }
    func choice(_ values:Binding<Set<String>>,_ path:String) -> Binding<Bool> {
        Binding(get:{ values.wrappedValue.contains(path) },set:{ checked in
            if checked { values.wrappedValue.insert(path) } else { values.wrappedValue.remove(path) }
        })
    }
    var remnants: some View {
        VStack(spacing:18) {
            Card {
                HStack(spacing:14) {
                    Label("잔여 파일 후보",systemImage:"doc.text.magnifyingglass").font(.headline)
                    Text("\(m.remnants.count)개").foregroundStyle(muted)
                    Spacer()
                    if m.findingRemnants { ProgressView().controlSize(.small) }
                    Button("다시 찾기") { m.loadRemnants() }.disabled(m.findingRemnants || m.deleting)
                }
                Text("설치된 앱을 찾지 못했고 두 곳 이상에 같은 앱 식별자가 있는 경우예요. 외장 디스크의 앱이나 개발 도구가 쓰는 데이터일 수도 있어요. 필요한 항목인지 직접 확인하세요.")
                    .font(.callout).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                TextField("앱 식별자로 검색",text:$m.remnantSearch).textFieldStyle(.roundedBorder)
                let items = m.remnants.filter { m.remnantSearch.isEmpty || $0.id.localizedCaseInsensitiveContains(m.remnantSearch) }
                if items.isEmpty { empty(m.findingRemnants ? "설치된 앱과 지원 폴더를 대조하고 있어요." : "확인 가능한 범위에 조건을 만족하는 후보가 없어요.") }
                LazyVStack(spacing:12) {
                    ForEach(items) { item in
                        HStack(spacing:14) {
                            Image(systemName:"folder").font(.title2).foregroundStyle(accent).frame(width:40,height:40).background(accent.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
                            VStack(alignment:.leading,spacing:5) {
                                Text(item.id).font(.headline).lineLimit(1).truncationMode(.middle)
                                Text("\(item.count)개 경로" + (item.blocked ? " · 일부 보호" : " · 소유 앱 확인 필요")).font(.caption).foregroundStyle(muted)
                            }
                            Spacer()
                            Text(size(item.bytes)).font(.headline).monospacedDigit()
                            Button("파일 검토") { m.reviewRemnant(item.id) }.disabled(m.findingRemnants || m.deleting)
                        }
                        Divider()
                    }
                }
            }
        }
    }

    @ViewBuilder func comparison(_ report:StorageAudit) -> some View {
        let current = StorageAudit.capture(m)
        let roots = report.largerGroups(than:current?.buckets ?? [:],nested:false)
        let children = report.largerGroups(than:m.libraryBuckets,nested:true)
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("측정 내역",systemImage:"chart.bar").font(.headline)
                Spacer()
                Text(report.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(muted)

            }
            HStack(spacing:24) {
                segment("비교 기준 폴더",report.measured,accent)
                segment(report.difference >= 0 ? "일반 조사 차이" : "폴더 합계 초과",abs(report.difference),colors[2])
                Spacer()
            }
            if !roots.isEmpty {
                Text("별도 측정에서 더 크게 나온 곳").font(.callout.bold())
                ForEach(roots,id:\.0) { name,delta in
                    HStack { Text(name); Spacer(); Text("+" + size(delta)).monospacedDigit() }
                    if name == "내 앱 데이터" {
                        ForEach(children,id:\.0) { child,bytes in
                            HStack { Text("↳ " + child); Spacer(); Text("+" + size(bytes)).monospacedDigit() }
                                .padding(.leading,12).font(.caption).foregroundStyle(muted)
                        }
                    }
                }
            }
            if let extra = report.systemSizes {
                Text("관리자 측정 · 접근 제한이 남을 수 있어요").font(.callout.bold())
                if let stamp = report.systemMeasuredAt {
                    Text(Date(timeIntervalSince1970:stamp).formatted(date:.abbreviated,time:.shortened)).font(.caption)
                }
                if report.systemPartial == true || (report.systemWarnings ?? 0) > 0 {
                    Text("읽을 수 없는 항목은 관리자 측정에서도 제외했어요.").font(.caption)
                }
                ForEach(extra.keys.sorted(),id:\.self) { key in
                    HStack {
                        Text(key)
                        Spacer()
                        Text(report.buckets[key].map { "일반 " + size($0) } ?? "일반 측정 제외")
                        Text("관리자 " + size(extra[key] ?? 0)).monospacedDigit()
                    }
                }
            }
            Text("같은 폴더는 한 번만 계산합니다. 추가 추정치는 일반 조사에서 확인하지 못한 차이 안에서만 표시해요.").font(.caption).foregroundStyle(muted)
        }.padding(16).background(accent.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
    }

    var applications: some View {
        Card {
            HStack {
                Text("설치된 앱").font(.system(size:18,weight:.bold))
                Text("\(m.apps.count)").foregroundStyle(muted)
                if m.loadingApps { ProgressView().controlSize(.small) }
                Spacer()
                Button(m.appSortByLastUsed ? "오래된 사용순" : "용량순") { m.appSortByLastUsed.toggle() }
                    .help("정렬 기준 전환")
                TextField("앱 이름 검색",text:$m.search).textFieldStyle(.roundedBorder).frame(width:230)
            }
            Text("목록은 용량순 또는 오래된 사용순으로 볼 수 있어요. 정리 검토에서 관련 데이터와 따로 확인할 항목을 살펴보세요.").font(.system(size:12)).foregroundStyle(muted)
            if m.filteredApps.isEmpty { empty(m.loadingApps ? "설치된 앱을 찾고 있어요." : "조건에 맞는 앱이 없습니다.") }
            LazyVStack(spacing:10) {
                ForEach(m.filteredApps) { e in
                    HStack(spacing:14) {
                        Image(nsImage:NSWorkspace.shared.icon(forFile:e.path)).resizable().frame(width:38,height:38)
                        VStack(alignment:.leading,spacing:5) {
                            Text(e.name.replacingOccurrences(of:".app",with:"")).font(.system(size:14,weight:.semibold))
                            Text(e.path.replacingOccurrences(of:home,with:"~") + (e.lastUsed.map { " · 최근 사용 " + $0.formatted(date:.abbreviated,time:.omitted) } ?? " · 사용 기록 없음")).font(.system(size:10)).foregroundStyle(muted).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text(e.excluded ? "미확인" : size(e.bytes) + (e.complete && e.excludedPaths.isEmpty ? "" : "+")).font(.system(size:14,weight:.medium,design:.rounded)).frame(width:105,alignment:.trailing)
                        Button("정리 검토") { m.prepare(e) }.disabled(e.path == Bundle.main.bundlePath || e.excluded)
                    }.padding(.vertical,9)
                    Divider().opacity(0.5)
                }
            }
        }
    }
    func removal(_ review:Review) -> some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:14) {
                if let app = review.app {
                    Image(nsImage:NSWorkspace.shared.icon(forFile:app)).resizable().frame(width:46,height:46)
                } else { Image(systemName:"folder").font(.largeTitle).foregroundStyle(accent) }
                VStack(alignment:.leading,spacing:4) {
                    Text(review.title).font(.title2.bold()).lineLimit(1)
                    Text(m.result.isEmpty ? "휴지통으로 옮길 항목 검토" : "이동 결과와 남은 항목").foregroundStyle(muted)
                }
                Spacer()
                if !m.preparing && m.result.isEmpty {
                    VStack(alignment:.trailing,spacing:3) {
                        Text(size(m.selectionBytes)).font(.title2.bold()).foregroundStyle(accent)
                        Text("\(m.selected.count)개 선택").font(.caption).foregroundStyle(muted)
                    }
                }
            }
            Divider()
            if m.verifying {
                ProgressView("남은 항목을 다시 확인하고 있어요…").frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if m.preparing || m.deleting {
                ProgressView(m.deleting ? "이동 후 원래 경로와 휴지통을 확인하고 있어요…" : "경로와 용량을 확인하고 있어요…").frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if !m.result.isEmpty {
                ScrollView { Text(m.result).textSelection(.enabled).lineSpacing(6).frame(maxWidth:.infinity,alignment:.leading) }
            } else {
                Text(review.isRemnant ? "설치된 앱을 찾지 못한 후보예요. 문서나 로그인 정보가 포함될 수 있습니다. 확인한 경로만 선택하세요." : review.app == nil ? "폴더를 선택하면 안의 파일도 함께 이동해요. 동기화 중인 항목은 다른 기기에도 반영될 수 있어요." : "앱 본체만 기본 선택돼요. 앱 데이터에는 문서와 로그인 정보가 있을 수 있어요. VPN·보안 앱·드라이버는 제조사 제거 도구를 사용하세요.")
                    .font(.callout).fixedSize(horizontal:false,vertical:true).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(accent.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
                if review.app != nil {
                    HStack {
                        Text("이동 가능 \(m.eligible.count)개 · 보호 \(m.candidates.count - m.eligible.count)개").font(.callout)
                        Spacer()
                        if let app = review.app, m.eligible.contains(app) && m.eligible.count > 1 {
                            Button(m.selected == m.eligible ? "앱 본체만 선택" : "관련 데이터까지 모두 선택") {
                                m.selected = m.selected == m.eligible ? [app] : m.eligible
                            }
                        }
                    }
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        if !review.includedServices.isEmpty {
                            Label("앱에 포함된 구성 요소 · " + review.includedServices.joined(separator:", "),systemImage:"puzzlepiece.extension")
                                .font(.callout).foregroundStyle(.secondary)
                            Text("별도로 설치된 구성 요소까지 제거하려면 제조사의 제거 기능을 먼저 사용하세요.").font(.caption)
                        }
                        ForEach(review.vendorTools,id:\.self) { path in
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:path)]) } label: {
                                Label("제거 도구 후보를 Finder에서 확인 · " + (path as NSString).lastPathComponent,systemImage:"folder")
                            }.help(path)
                        }
                        ForEach([true,false],id:\.self) { allowed in
                            let items = m.candidates.filter { $0.selectable == allowed }
                            if !items.isEmpty {
                                Text(allowed ? (review.isRemnant ? "잔여 파일 후보 · 직접 선택" : review.app == nil ? "선택한 파일과 폴더" : "앱 본체와 식별자가 일치하는 항목") : "보호 중 · 확인만 가능").font(.headline)
                                ForEach(items) { c in
                                    HStack(spacing:12) {
                                        if allowed {
                                            Toggle(c.location.label,isOn:choice($m.selected,c.path)).labelsHidden().toggleStyle(.checkbox).disabled(c.path == review.app)
                                        } else { Image(systemName:"lock").foregroundStyle(muted) }
                                        VStack(alignment:.leading,spacing:5) {
                                            Text(c.location.label).fontWeight(.medium)
                                            Text(c.path.replacingOccurrences(of:home,with:"~")).font(.caption).foregroundStyle(muted).textSelection(.enabled)
                                            if let reason = c.restriction { Text(reason).font(.caption).foregroundStyle(.secondary) }
                                        }
                                        Spacer()
                                        Text(c.bytes.map(size) ?? "미확인").monospacedDigit()
                                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:c.path)]) } label: { Image(systemName:"magnifyingglass") }.buttonStyle(.plain).help("Finder에서 보기")
                                    }
                                    Divider()
                                }
                            }
                        }
                    }.padding(.trailing,6)
                }
            }
            Text(review.app == nil ? "휴지통은 자동으로 비우지 않아요." : "확인한 경로만 표시합니다. 시스템 확장과 다른 이름으로 저장된 데이터가 남을 수 있어요.").font(.caption).foregroundStyle(muted)
            HStack {
                if m.lastReport?.checked == true {
                    if let id = review.bundleID, let last = m.lastReport, !last.remaining.isEmpty,
                       (review.isRemnant || (review.app.map { last.moved.contains($0) } ?? false)) {
                        Button("남은 데이터 검토") { m.reviewRemnant(id) }.disabled(m.verifying)
                    }
                    Button("남은 항목 다시 확인") { m.checkAgain() }.disabled(m.verifying)
                }
                if !m.result.isEmpty { Button("휴지통 보기") { NSWorkspace.shared.open(URL(fileURLWithPath:home + "/.Trash")) } }
                Spacer()
                Button(m.result.isEmpty ? "취소" : "닫기") { m.review = nil }.disabled(m.deleting)
                if m.result.isEmpty {
                    Button("휴지통으로 이동") { m.confirm = true }.buttonStyle(.borderedProminent).tint(accent)
                        .disabled(m.preparing || m.deleting || m.checkingSystem || m.selected.isEmpty || (review.app.map { !m.selected.contains($0) } ?? false))
                }
            }
        }.padding(26).frame(width:670,height:540).interactiveDismissDisabled(m.deleting)
        .alert("\(m.selected.count)개 항목을 휴지통으로 옮길까요?",isPresented:$m.confirm) {
            Button("취소",role:.cancel) {}
            Button("휴지통으로 이동",role:.destructive) { m.trash() }
        } message: { Text((review.isRemnant || (review.app != nil && m.selected.count > 1) ? "선택한 앱 데이터에는 문서와 로그인 정보가 포함될 수 있습니다. " : "") + "합계는 \(size(m.selectionBytes))입니다. 휴지통은 비우지 않습니다.") }
    }
    func metric(_ label:String,_ value:String,_ color:Color) -> some View { VStack(alignment:.leading,spacing:7) { Text(label).font(.system(size:12)).foregroundStyle(muted); Text(value).font(.system(size:25,weight:.bold,design:.rounded)).foregroundStyle(color) } }
    func display(_ e:Entry) -> String { switch e.path { case home + "/.Trash": return "휴지통"; case home + "/Downloads": return "다운로드"; case home + "/Library": return "내 앱 데이터"; case "/Applications": return "응용 프로그램"; case "/Library": return "공용 라이브러리"; case "/private": return "시스템 작업 데이터"; case systemResources: return "시스템 리소스"; case assetRoot: return "다운로드한 시스템 리소스"; case simulatorRoot: return "iOS 시뮬레이터"; case dataRoot + "/usr": return "시스템 도구"; case "/opt": return "추가 개발 도구"; case "/Users/Shared": return "공유 폴더"; case "/private/var": return "시스템 작업 데이터"; default: return e.name } }
    func icon(_ e:Entry) -> String { e.path == "/Applications" ? "square.grid.2x2" : e.name == "Library" ? "externaldrive" : "folder" }
    func empty(_ text:String) -> some View { Text(text).font(.system(size:14)).foregroundStyle(muted).frame(maxWidth:.infinity).padding(35) }
    func row(_ e:Entry,index:Int,maxBytes:Int64, action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:14) {
                Image(systemName:icon(e)).font(.system(size:18)).foregroundStyle(colors[index % colors.count]).frame(width:34,height:34).background(colors[index % colors.count].opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:5) { Text(display(e)).font(.system(size:13,weight:.semibold)).lineLimit(1); Text(e.path.replacingOccurrences(of:home,with:"~")).font(.system(size:10)).foregroundStyle(muted).lineLimit(1).truncationMode(.middle) }.frame(maxWidth:.infinity,alignment:.leading)
                GeometryReader { geo in RoundedRectangle(cornerRadius:3).fill(colors[index % colors.count].opacity(0.18)).overlay(alignment:.leading) { RoundedRectangle(cornerRadius:3).fill(colors[index % colors.count]).frame(width:max(2,geo.size.width * min(1,Double(e.bytes)/Double(max(1,maxBytes))))) } }.frame(width:120,height:6)
                Text(e.excluded ? "조사 제외" : e.bytes == 0 && !e.complete ? "미확인" : size(e.bytes) + (e.complete ? "" : "+")).font(.system(size:13,weight:.semibold,design:.rounded)).frame(width:90,alignment:.trailing)
                Image(systemName:"chevron.right").font(.system(size:11)).foregroundStyle(muted)
            }.padding(.vertical,7).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(e.excluded)
    }
}
@main struct Launcher {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().elementsEqual(["--storage-audit"]) { exit(StorageAudit.run()) }
        if CommandLine.arguments.dropFirst().elementsEqual(["--storage-audit","--system"]) { exit(StorageAudit.run(includeSystem:true)) }
        SpaceApp.main()
    }
}
struct SpaceApp: App {
    var body: some Scene { WindowGroup("여백 · Mac 저장 공간") { ContentView() }.defaultSize(width:1160,height:820).windowStyle(.hiddenTitleBar) }
}
