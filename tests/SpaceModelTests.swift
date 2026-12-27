import SwiftUI
import AppKit

@main struct Tests {
 static func main() throws {
 let planned = scanRoots("/Users/test",names:["Library",".Trash","Downloads","Desktop","Documents","Pictures","Music","Movies","Projects",".npm","../escape","",".",".."])
 assert(planned.contains("/Users/test/Projects"))
 assert(planned.contains("/Users/test/.npm"))
 assert(planned.contains("/Applications"))
 for name in ["Library",".Trash","Downloads","Desktop","Documents","Pictures","Music","Movies"] { assert(planned.contains("/Users/test/" + name)) }
 assert(planned.contains("/Library") && planned.contains("/private"))
 assert(planned.contains(systemResources) && planned.contains("/opt"))
 assert(!planned.contains(simulatorRoot))
 let batches = scanBatches(planned,userHome:"/Users/test")
 assert(batches.flatMap { $0 }.sorted() == planned.sorted())
 for name in ["Desktop","Documents","Downloads","Library"] {
    assert(batches.contains(["/Users/test/" + name]))
 }
 let roots = scanRoots("/Users/test",names:["Library"],dataNames:["Users","Library","private","System","Volumes","opt","usr","extra","../bad"])
 assert(roots.contains(dataRoot + "/extra") && roots.contains("/Users/Shared"))
 assert(!roots.contains(dataRoot + "/Users") && !roots.contains(dataRoot + "/Volumes"))
 assert(!roots.contains(dataRoot + "/Library") && !roots.contains(dataRoot + "/../bad"))
 for root in roots { assert(!roots.contains { $0.hasPrefix(root + "/") }) }
 let fixture: [String:Any] = ["Containers":[
   ["CapacityCeiling":Int64(90),"CapacityFree":Int64(5),"Volumes":[["DeviceIdentifier":"elsewhere","CapacityInUse":Int64(85),"Roles":["Data"]]]],
   ["CapacityCeiling":Int64(1000),"CapacityFree":Int64(200),"Volumes":[
     ["DeviceIdentifier":"local","CapacityInUse":Int64(650),"Roles":["Data"]],
     ["DeviceIdentifier":"os","CapacityInUse":Int64(100),"Roles":["System"]],
     ["DeviceIdentifier":"vm","CapacityInUse":Int64(30),"Roles":["VM"]]]]]]
 let usage = VolumeUsage.parse(fixture,device:"local")!
 assert(usage.outsideData == 150 && usage.other.values.reduce(0,+) == 150)
 assert(usage.other["macOS"] == 100 && usage.other["APFS 컨테이너 차이"] == 20)
 assert(VolumeUsage.parse(fixture,device:"unknown") == nil)
 let breakdown = SpaceModel()
 breakdown.total = usage.total; breakdown.free = usage.free; breakdown.volumes = usage
 breakdown.recordMeasurement(systemResources,bytes:600,complete:true)
 assert(breakdown.remainingBytes == 50 && breakdown.used == 800)
 breakdown.recordMeasurement("/opt",bytes:80,complete:true)
 assert(breakdown.remainingBytes == -30)
 breakdown.volumes = nil
 assert(breakdown.remainingBytes == 120)
 assert(!planned.contains("/Users/test/"))
 assert(!planned.contains("/Users/test/."))
 assert(!planned.contains("/Users/test/.."))
 assert(!planned.contains("/Users/test/../escape"))
 let fm = FileManager.default
 let root = URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent(".build").appendingPathComponent("mac-space-test-" + UUID().uuidString).path
 try fm.createDirectory(atPath:root,withIntermediateDirectories:true)
 defer { try? fm.removeItem(atPath:root) }
 let cleaner = Cleanup(userHome:root,sharedApps:root + "/SharedApps",sharedLibrary:root + "/Shared")
 let app = root + "/Applications/Tools/Example.app"
 try fm.createDirectory(atPath:app + "/Contents",withIntermediateDirectories:true)
 let info: [String:Any] = ["CFBundleIdentifier":"org.example.fixture", "CFBundlePackageType":"APPL"]
 let data = try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
 try data.write(to:URL(fileURLWithPath:app + "/Contents/Info.plist"))
 let inventory = cleaner.appPaths()
 assert(inventory == [app])
 let plan = cleaner.appReview(app,inventory:inventory)!
 let paths = plan.locations.filter { $0.protection == nil }.map(\.path)
 let cache = root + "/Library/Caches/org.example.fixture"
 let settings = root + "/Library/Preferences/org.example.fixture.plist"
 let named = root + "/Library/Application Support/Example"
 let service = root + "/Shared/LaunchAgents/org.example.fixture.plist"
 let shared = root + "/Library/Group Containers/org.example.fixture"
 let linked = root + "/Library/Logs/org.example.fixture"
 assert(paths.count == 15 && paths.contains(cache) && paths.contains(settings))
 assert(!paths.contains(shared) && !paths.contains(service) && !paths.contains(named))
 assert(cleaner.appReview(root + "/missing.app",inventory:inventory) == nil)
 let bin = root + "/TestBin"
 func makeFile(_ path:String) throws {
    try fm.createDirectory(atPath:(path as NSString).deletingLastPathComponent,withIntermediateDirectories:true)
    try Data(repeating:7,count:8192).write(to:URL(fileURLWithPath:path))
 }
 for path in [cache,settings,named,service,shared] { try makeFile(path) }
 try fm.createDirectory(atPath:bin,withIntermediateDirectories:true)
 try fm.createDirectory(atPath:root + "/Library/Logs",withIntermediateDirectories:true)
 try fm.createSymbolicLink(atPath:linked,withDestinationPath:settings)
 let byHost = root + "/Library/Preferences/ByHost/org.example.fixture."
 let perHost = byHost + UUID().uuidString + ".plist"
 let otherHost = byHost + "other." + UUID().uuidString + ".plist"
 let scripts = root + "/Library/Application Scripts/org.example.fixture"
 let uninstaller = root + "/Applications/Tools/Uninstall Example.app"
 let ext = app + "/Contents/Library/SystemExtensions/Test.systemextension"
 try fm.createDirectory(atPath:uninstaller,withIntermediateDirectories:true)
 try fm.createDirectory(atPath:ext,withIntermediateDirectories:true)
 for path in [perHost,otherHost,scripts] { try makeFile(path) }
 let extended = cleaner.appReview(app,inventory:cleaner.appPaths())!
 assert(extended.vendorTools == [uninstaller] && extended.includedServices == ["시스템 확장"])
 let extras = cleaner.inspect(extended).filter(\.selectable).map(\.path)
 assert(extras.contains(perHost) && extras.contains(scripts) && !extras.contains(otherHost))
 for path in [perHost,otherHost,scripts,uninstaller,ext] { try fm.removeItem(atPath:path) }
 let options = cleaner.inspect(plan)
 assert(options.filter(\.selectable).map(\.path) == [app,cache,settings])
 func forbidden(_ path:String) -> String? { fatalError("Unexpected move: " + path) }
 let stopped: (String,String) -> Bool = { _,_ in false }
 for rejected: Set<String> in [[cache],[app,shared],[app,named],[app,linked],[app,service],[app,root + "/unrelated"]] {
    assert(!cleaner.move(plan,candidates:options,selected:rejected,running:stopped,moveItem:forbidden).issues.isEmpty)
 }
 assert(!cleaner.move(plan,candidates:options,selected:[app],running:{ _,_ in true },moveItem:forbidden).issues.isEmpty)
 let duplicate = root + "/Applications/Duplicate.app"
 try fm.copyItem(atPath:app,toPath:duplicate)
 assert(cleaner.hasOtherCopy(plan,inventory:cleaner.appPaths()))
 assert(cleaner.inspect(plan,otherCopy:true).filter(\.selectable).map(\.path) == [app])
 assert(!cleaner.move(plan,candidates:options,selected:[app,cache],running:stopped,moveItem:forbidden).issues.isEmpty)
 try fm.removeItem(atPath:duplicate)
 let failed = cleaner.move(plan,candidates:options,selected:[app,cache],running:stopped) { path in
    assert(path == app)
    throw CocoaError(.fileWriteNoPermission)
 }
 assert(failed.moved.isEmpty && failed.remaining.contains(cache) && failed.remaining.contains(app))
 let unverified = cleaner.move(plan,candidates:options,selected:[app,cache],running:stopped) { path in
    assert(path == app)
    return path
 }
 assert(unverified.moved.isEmpty && !unverified.issues.isEmpty)
 func moveToTestBin(_ path:String) throws -> String? {
    let dest = bin + "/" + UUID().uuidString
    try fm.moveItem(atPath:path,toPath:dest)
    return dest
 }
 let moved = cleaner.move(plan,candidates:options,selected:[app,cache],running:stopped) { path in
    if path == cache { assert(!fm.fileExists(atPath:app)) }
    return try moveToTestBin(path)
 }
 assert(moved.moved == [app,cache] && moved.remaining.contains(settings) && moved.remaining.contains(service))
 assert(fm.fileExists(atPath:settings) && !fm.fileExists(atPath:cache))
 assert(moved.unknown.contains(linked))
 try makeFile(cache)
 try makeFile(perHost)
 let recheck = cleaner.verify(plan,candidates:options,previous:moved)
 assert(recheck.remaining.contains(cache) && !recheck.moved.contains(cache))
 assert(recheck.remaining.contains(perHost) && recheck.moved.contains(app))
 // Compare totals only on the same volume, for a short-lived measurement.
 let systemOutput = "123\t/private\n234\t/Library\n345\t" + systemResources + "\n"
 assert(StorageAudit.parseSystemSizes(systemOutput)?["시스템 작업 데이터"] == 123 * 1024)
 assert(StorageAudit.parseSystemSizes("999\t/private\n") == nil)
 assert(StorageAudit.parseSystemSizes(systemOutput + "123\t/private\n") == nil)
 assert(StorageAudit.parseSystemSizes(systemOutput.replacingOccurrences(of:"/private",with:"/unknown")) == nil)
 let now = Date()
 let audit = StorageAudit(date:now,device:4,capacity:1000,used:800,data:650,measured:600,denied:1,buckets:["내 앱 데이터":300])
 assert(audit.valid(for:usage,device:4,now:now) && audit.difference == 50)
 assert(!audit.valid(for:usage,device:5,now:now) && !audit.valid(for:usage,device:4,now:now.addingTimeInterval(3601)))
 // A supplemental reading can explain only counted differences in blocked roots.
 let systemLines = StorageAudit.systemRoots.enumerated().map { "\($0.offset+1)\t\($0.element)" }
 let hiddenLines = StorageAudit.hiddenRoots.map { "4\t" + $0 }
 let fullLines = (systemLines + hiddenLines).joined(separator:"\n")
 guard case .measured(let fullSizes,false) = SystemCheck.parse(fullLines) else { fatalError("complete read") }
 assert(fullSizes.count == 6)
 guard case .measured(let partialSizes,true) = SystemCheck.parse(systemLines.joined(separator:"\r") + "\rPARTIAL") else { fatalError("partial read") }
 assert(partialSizes.count == 3)
 for invalid in [systemOutput, "PARTIAL", fullLines + "\n" + hiddenLines[0],fullLines + "\n999\t/Users",fullLines + "\n0\t/private",fullLines + "\n-1\t/opt"] {
     guard case .failed = SystemCheck.parse(invalid) else { fatalError("invalid report") }
 }
 let scanEntries = [
    Entry(path:"/private",bytes:50,excludedPaths:["/private/var/no"]),
    Entry(path:"/Library",bytes:200),
    Entry(path:systemResources,bytes:250),
    Entry(path:StorageAudit.hiddenRoots[2],bytes:0,excludedPaths:[StorageAudit.hiddenRoots[2]])]
 let rejectedPaths:Set<String> = ["/private/var/no", StorageAudit.hiddenRoots[2]]
 var supplementary = StorageAudit(date:now,device:4,capacity:1000,used:800,data:650,measured:500,denied:2,buckets:["시스템 작업 데이터":60,"공용 라이브러리":200,"시스템 리소스":250,"파일 변경 기록":0],systemSizes:["시스템 작업 데이터":100,"공용 라이브러리":250,"시스템 리소스":250,"파일 변경 기록":10])
 func summary(_ input:StorageAudit?, _ time:Date = now, _ denied:Set<String>? = nil) -> SpaceAccounting {
     SpaceAccounting(used:800,volume:usage,entries:scanEntries,denied:denied ?? rejectedPaths,audit:input,device:4,now:time)
 }
 let paired = summary(supplementary)
 assert(paired.supplemental==50 && paired.excluded==100 && paired.measured+paired.other+paired.supplemental+paired.excluded==800)
 assert(summary(nil).excluded==150 && summary(supplementary,now,[]).supplemental==0)
 assert(summary(supplementary,now.addingTimeInterval(3601)).supplemental==0)
 supplementary.systemMeasuredAt=now.timeIntervalSince1970+120
 assert(summary(supplementary).supplemental==0)
 supplementary.systemMeasuredAt=nil
 supplementary.systemSizes?["시스템 작업 데이터"]=450
 assert(summary(supplementary).supplemental==0)
 let excess = SpaceAccounting(used:800,volume:usage,entries:[Entry(path:"/private",bytes:690)],denied:[],audit:nil,device:4,now:now)
 assert(excess.gap == -40 && excess.excluded==0 && excess.supplemental==0)
 let noVolume = SpaceAccounting(used:800,volume:nil,entries:scanEntries,denied:rejectedPaths,audit:supplementary,device:4,now:now)
 assert(noVolume.other==0 && noVolume.excluded==300)
 let visibility = SpaceModel()
 visibility.entries = scanEntries
 assert(visibility.visibleEntries.count==3 && visibility.visibleEntries.contains { $0.path == "/private" })
 var spaceReport = MoveReport()
 spaceReport.freeChange = 0
 assert(spaceReport.summary.contains("변화 없음"))
 spaceReport.freeChange = -4096
 assert(spaceReport.summary.contains("−"))
 print("PASS: exclusion accounting, root overlap, partial and stale admin readings, before/after free space")
 let library = root + "/Library"
 var subtotals = ScanContext()
 subtotals.groupRoot = library
 let bucketTotal = measureDetails(library,context:&subtotals)
 for path in ["Caches","Application Support","Group Containers"] {
    let label = StorageAudit.libraryGroups[path]!
    assert(subtotals.groups[label] == measureDetails(library + "/" + path).bytes)
 }
 assert(subtotals.groups.values.reduce(0,+) <= bucketTotal.bytes)
 let ghost = "org.yeobaek-test.removed"
 let ghostCache = library + "/Caches/" + ghost
 let ghostPref = library + "/Preferences/" + ghost + ".plist"
 let lookalike = ghostCache + ".helper"
 try makeFile(ghostCache)
 assert(!cleaner.remnants(inventory:[]).contains { $0.id == ghost })
 try makeFile(ghostPref)
 try makeFile(lookalike)
 assert(!cleaner.isAbsent(ghost,installed:[ghost + ".extension"]))
 assert(!cleaner.isAbsent(ghost,installed:["org.yeobaek-test"]))
 assert(!Cleanup.eligibleIdentifier("com.apple.Finder") && !Cleanup.eligibleIdentifier("../invalid"))
 assert(Cleanup.eligibleIdentifier("org.example.my_tool") && !Cleanup.eligibleIdentifier("org.example.bad/id"))
 let underscoreApp = root + "/Applications/My_Tool.app"
 try makeFile(underscoreApp + "/Contents/Info.plist")
 try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":"org.example.my_tool"],format:.xml,options:0).write(to:URL(fileURLWithPath:underscoreApp + "/Contents/Info.plist"))
 assert(cleaner.appID(underscoreApp) == "org.example.my_tool")
 try fm.removeItem(atPath:underscoreApp)
 let sortModel = SpaceModel()
 assert(sortModel.folder.isEmpty)
 let older = Date(timeIntervalSince1970: 1_700_000_000)
 let newer = Date(timeIntervalSince1970: 1_750_000_000)
 sortModel.apps = [
    Entry(path:"/Applications/BigRecent.app",bytes:500,lastUsed:newer),
    Entry(path:"/Applications/SmallUnused.app",bytes:100,lastUsed:nil),
    Entry(path:"/Applications/MidOld.app",bytes:300,lastUsed:older)
 ]
 assert(sortModel.filteredApps.map(\.name) == ["BigRecent.app","MidOld.app","SmallUnused.app"])
 sortModel.appSortByLastUsed = true
 assert(sortModel.filteredApps.map(\.name) == ["SmallUnused.app","MidOld.app","BigRecent.app"])
 sortModel.detail = [
    Entry(path:root + "/Downloads/b.txt",bytes:100),
    Entry(path:root + "/Downloads/a.txt",bytes:50),
    Entry(path:root + "/Downloads/hidden",bytes:999,excludedPaths:[root + "/Downloads/hidden"])
 ]
 assert(sortModel.filteredDetail.map(\.name) == ["b.txt","a.txt"])
 sortModel.detailSortByName = true
 assert(sortModel.filteredDetail.map(\.name) == ["a.txt","b.txt"])
 sortModel.detailSearch = "b."
 assert(sortModel.filteredDetail.map(\.name) == ["b.txt"])
 let ghosts = cleaner.remnants(inventory:[])
 assert(ghosts.contains { $0.id == ghost && $0.count == 2 })
 let old = cleaner.remnantReview(ghost,inventory:[])!
 let oldFiles = cleaner.inspect(old)
 assert(oldFiles.allSatisfy(\.selectable) && oldFiles.count == 2 && old.isRemnant)
 let reinstalled = root + "/Applications/Returned.app"
 let returnedManifest = reinstalled + "/Contents/Info.plist"
 try makeFile(returnedManifest)
 try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":ghost],format:.xml,options:0).write(to:URL(fileURLWithPath:returnedManifest))
 assert(cleaner.remnantReview(ghost,inventory:cleaner.appPaths()) == nil)
 assert(!cleaner.move(old,candidates:oldFiles,selected:[ghostCache],running:stopped,moveItem:forbidden).issues.isEmpty)
 let background = root + "/Shared/LaunchAgents/auto-helper.plist"
 try PropertyListSerialization.data(fromPropertyList:["Label":"unrelated.label","ProgramArguments":[reinstalled + "/Contents/MacOS/Example"]],format:.xml,options:0).write(to:URL(fileURLWithPath:background))
 assert(cleaner.appReview(reinstalled,inventory:cleaner.appPaths())!.locations.contains { $0.path == background && $0.protection != nil })
 try fm.removeItem(atPath:reinstalled)
 try PropertyListSerialization.data(fromPropertyList:["Label":ghost + ".helper"],format:.xml,options:0).write(to:URL(fileURLWithPath:background))
 assert(cleaner.remnantReview(ghost,inventory:[]) == nil)
 assert(!cleaner.move(old,candidates:oldFiles,selected:[ghostCache],running:stopped,moveItem:forbidden).issues.isEmpty)
 try fm.removeItem(atPath:background)
 let active = library + "/LaunchAgents/" + ghost + ".plist"
 try makeFile(active)
 assert(cleaner.remnantReview(ghost,inventory:[]) == nil)
 try fm.removeItem(atPath:active)
 assert(!cleaner.move(old,candidates:oldFiles,selected:[ghostCache],running:{ _,_ in true },moveItem:forbidden).issues.isEmpty)
 let removeCache = cleaner.move(old,candidates:oldFiles,selected:[ghostCache],running:stopped,moveItem:moveToTestBin)
 assert(removeCache.moved == [ghostCache] && removeCache.remaining.contains(ghostPref))
 assert(fm.fileExists(atPath:lookalike) && fm.fileExists(atPath:ghostPref))
 let fileA = root + "/Downloads/Folder/a.txt"
 let fileB = root + "/Downloads/b.txt"
 let folder = root + "/Downloads/Folder"
 try makeFile(fileA); try makeFile(fileB)
 for rejected in [root,root + "/Downloads",root + "/Downloads/../Library/file",root + "/Desktop/X.app/file",root + "/Documents/.hidden",root + "/Library/data",root + "/Pictures/A.photoslibrary/file","/System/file"] {
    assert(cleaner.fileReview([rejected]) == nil)
 }
 let alias = root + "/Downloads/Alias"
 try fm.createSymbolicLink(atPath:alias,withDestinationPath:folder)
 assert(!cleaner.inspect(cleaner.fileReview([alias + "/a.txt"])!).first!.selectable)
 let filePlan = cleaner.fileReview([fileA,fileB,folder,fileB])!
 assert(filePlan.locations.map(\.path) == [folder,fileB])
 let nested = folder + "/Backups/Photo.photoslibrary"
 try fm.createDirectory(atPath:nested,withIntermediateDirectories:true)
 assert(!cleaner.inspect(filePlan)[0].selectable)
 try fm.removeItem(atPath:nested)
 let snapshot = cleaner.inspect(filePlan)
 assert(snapshot.count == 2 && snapshot.allSatisfy(\.selectable))
 try fm.moveItem(atPath:fileB,toPath:fileB + ".old")
 try makeFile(fileB)
 let stale = cleaner.move(filePlan,candidates:snapshot,selected:[folder,fileB],running:stopped,moveItem:forbidden)
 assert(!stale.issues.isEmpty)
 let partial = cleaner.move(filePlan,candidates:cleaner.inspect(filePlan),selected:[folder,fileB],running:stopped) { path in
    if path == fileB { throw CocoaError(.fileWriteNoPermission) }
    return try moveToTestBin(path)
 }
 assert(partial.moved == [folder] && partial.remaining == [fileB] && !partial.issues.isEmpty)
 assert(fm.fileExists(atPath:fileB))
 try Data(repeating:42,count:8192).write(to:URL(fileURLWithPath:root + "/data"))
 try fm.createSymbolicLink(atPath:root + "/link",withDestinationPath:root + "/data")
 let listed = try children(root)
 assert(!listed.contains(root + "/link"))
 let (bytes,ok) = measure(root)
 assert(ok && bytes >= 8192)
 let absent = measureDetails(root + "/absent")
 assert(absent.complete && absent.excludedPaths == [root + "/absent"])
 // A hard link must not double-count allocated storage, and a symlink is not followed.
 let beforeLink = measureDetails(root).bytes
 try fm.linkItem(atPath:root + "/data",toPath:root + "/hard-link")
 assert(measureDetails(root).bytes == beforeLink)
 let links = LinkIndex()
 DispatchQueue.concurrentPerform(iterations:16) { i in
    var local = ScanContext(links:links)
    let item = measureDetails(root + (i % 2 == 0 ? "/data" : "/hard-link"),context:&local)
    assert(item.complete)
 }
 var after = ScanContext(links:links)
 assert(measureDetails(root + "/data",context:&after).bytes == 0)
 var context = ScanContext()
 let original = measureDetails(root + "/data",context:&context)
 let copy = measureDetails(root + "/hard-link",context:&context)
 assert(original.bytes > 0 && copy.bytes == 0)
 let odd = root + "/line\nbreak\tfile"
 try Data(repeating:9,count:8192).write(to:URL(fileURLWithPath:odd))
 assert(measureDetails(odd).complete && measureDetails(odd).bytes >= 8192)
 let blocked = root + "/locked"
 try fm.createDirectory(atPath:blocked,withIntermediateDirectories:true)
 try Data(repeating:7,count:4096).write(to:URL(fileURLWithPath:blocked + "/private-data"))
 try fm.setAttributes([.posixPermissions:0],ofItemAtPath:blocked)
 defer { try? fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:blocked) }
 let denied = measureDetails(blocked)
 assert(denied.deniedPaths == [blocked] && absent.deniedPaths.isEmpty)
 assert(denied.complete && denied.bytes == 0 && denied.excludedPaths == [blocked])
 let accessible = measureDetails(root)
 assert(accessible.complete && accessible.bytes >= 8192 && accessible.excludedPaths.contains(blocked))
 try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:blocked)
 let restored = measureDetails(root)
 assert(restored.complete && restored.excludedPaths.isEmpty && restored.bytes > accessible.bytes)
 let model = SpaceModel()
 model.recordMeasurement(root + "/restricted",bytes:4096,complete:false)
 model.recordMeasurement(root + "/readable",bytes:8192,complete:true)
 assert(model.entries.count == 2 && model.incomplete == 1)
 assert(model.entries[0].bytes == 4096 && !model.entries[0].complete)
 model.recordMeasurement(root + "/empty",bytes:0,complete:true)
 model.recordMeasurement(blocked,bytes:denied.bytes,complete:denied.complete,excludedPaths:denied.excludedPaths)
 assert(model.entries.count == 4 && model.measuredBytes == 12288)
 assert(model.excludedPaths == [blocked] && model.entries[3].excluded)
 assert(model.incomplete == 1) // Expected exclusions do not add warnings.
 let readableModel = SpaceModel()
 readableModel.recordMeasurement(root,bytes:accessible.bytes,complete:accessible.complete,excludedPaths:accessible.excludedPaths)
 assert(readableModel.incomplete == 0 && readableModel.excludedPaths == [blocked])
 model.capacity()
 assert(model.total > 0 && model.free >= 0 && model.free <= model.total)
 print("PASS: remnants, reinstallation, shared data, services, audit freshness and totals, independent scan groups, access denial classification, ByHost, vendor and extension discovery, recreated files, synthetic app + file moves, residuals, partial failure, replacement rejection, protected locations, duplicate apps, APFS totals, volume fallback, scan boundaries, cross-root deduplication, restricted-root exclusion, accessible siblings measured, permission exclusions, permission restoration, hard links, newline filenames, unconditional full scan roots, empty entries, bundle-ID matching, symlink exclusion, deletion scope rejection, disk capacity")
 }
}
