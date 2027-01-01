// 아주르 프로밀리아 런처 (비공식)
// 창 하나짜리 macOS 앱이에요. 실제 작업은 앱 안의 Contents/Resources/azurctl.sh가 해요.
import AppKit
import Carbon.HIToolbox
import Security
import SwiftUI
import AVFoundation

/// 굳음 확인 창과 진단 보내기 창. 런처 창이 닫혀 있어도, 굳은 게임이 전체 화면이어도 보이게 따로 띄워요.
@MainActor
final class HangPanel {
    static let shared = HangPanel()
    private var panel: NSPanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(model: LauncherModel) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200),
                            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            p.title = "아주르 프로밀리아 런처"
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.isFloatingPanel = true
            // 굳은 전체 화면 게임 위에도 보여야 해요
            p.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentViewController = NSHostingController(rootView: HangPromptView().environmentObject(model))
            panel = p
        }
        guard let p = panel, !p.isVisible else { return }
        p.center()
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.orderOut(nil) }
}

struct HangPromptView: View {
    @EnvironmentObject var m: LauncherModel

    @MainActor static func renderSamples(to dir: URL) {
        let m = LauncherModel()
        func save<V: View>(_ v: V, _ name: String) {
            let r = ImageRenderer(content: v.environmentObject(m).background(Color(nsColor: .windowBackgroundColor)))
            r.scale = 2
            if let tiff = r.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent(name))
            }
        }
        func shot(_ name: String) { save(HangPromptView(), name) }
        m.hangAskOpen = true; m.hangCountdown = 42; shot("hang-ask.png")
        m.hangCountdown = nil; shot("hang-ask-noauto.png")
        m.hangAskOpen = false; m.hangReport = URL(fileURLWithPath: "/tmp/hang-20261204-170946.txt"); shot("hang-report.png")
        if let u = LauncherModel.hangIssueURL(file: URL(fileURLWithPath: "/nonexistent/hang-20261204-170946.txt"), appVersion: m.appVersion) {
            try? u.absoluteString.write(to: dir.appendingPathComponent("issue-url.txt"), atomically: true, encoding: .utf8)
        }
        // 충돌 진단을 보낼지 묻는 창 (게임, NGM)
        m.reportIsCrash = true; m.crashExe = "AzurPromilia.exe"
        m.hangReport = URL(fileURLWithPath: "/tmp/crash-20261204-180000.txt"); shot("crash-report.png")
        m.crashExe = "NGM.exe"; shot("crash-report-ngm.png")
        let sample = dir.appendingPathComponent("crash-sample.txt")
        try? """
        ### 충돌 진단 (게임이 켜진 지 300초에 충돌) 2026-12-04 18:00:00
        런처 0.6.2.0, 런타임 p9, 엔진 default
        설정: cpu_limit=0 avx2=1 sem_reuse=1 hdr=0 upscale=0 retina=1 game_mode=1

        ## 충돌 (Wine 디버거)
        충돌한 프로그램: AzurPromilia.exe
        Unhandled exception: page fault on read access to 0x0000000000000010 in 64-bit code (0x00000180a1b2c3).
        Backtrace:
        =>0 0x00000180a1b2c3 in unityplayer (+0x1b2c3) (0x0000000031fea0)
          1 0x00000180a10010 in unityplayer (+0x10010) (0x0000000031ff00)
          2 0x006fffff9d14a9 in kernel32 (+0x114a9) (0000000000000000)
          3 0x006fffffbc0da3 in ntdll (+0x10da3) (0000000000000000)
        """.write(to: sample, atomically: true, encoding: .utf8)
        if let u = LauncherModel.hangIssueURL(file: sample, appVersion: m.appVersion, crash: "AzurPromilia.exe") {
            try? u.absoluteString.write(to: dir.appendingPathComponent("issue-url-crash.txt"), atomically: true, encoding: .utf8)
        }
        // 연달아 꺼졌을 때 런처 창에 뜨는 띠 (설정의 엔진은 저사양이라고 쳐요)
        m.engine = "lite"
        let troubles: [(Trouble, String)] = [
            (Trouble(kind: "crash", what: [], risky: ["cpu_limit", "hdr"], at: 1), "trouble-crash.png"),
            (Trouble(kind: "crash", what: [], risky: ["hdr", "engine"], at: 1), "trouble-crash-engine.png"),
            (Trouble(kind: "update", what: ["game", "unity", "ngm"], risky: ["engine"], at: 1), "trouble-update.png"),
            (Trouble(kind: "safe", what: ["ngm"], risky: [], at: 1), "trouble-safe.png"),
            (Trouble(kind: "safe", what: [], risky: ["engine"], at: 1), "trouble-safe-engine.png"),
        ]
        for (t, name) in troubles {
            save(TroubleNotice(t: t).padding(12).frame(width: 680).background(Color(white: 0.3)), name)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if m.hangAskOpen {
                Text("게임이 굳은 것 같아요").font(.system(size: 15, weight: .bold))
                Text("게임이 한동안 아무 반응이 없어요. 끄면 게임, 넥슨 플러그, Wine이 모두 꺼지고 저장하지 않은 진행은 사라져요. 진단은 기록 폴더에 남겨 뒀어요.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if let left = m.hangCountdown {
                    Text("답이 없으면 \(left)초 뒤에 자동으로 꺼요.")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                }
                HStack {
                    Spacer()
                    Button("기다리기") { m.stopHangAsk(waited: true) }
                    Button("게임 끄기") { m.forceQuitGame() }.keyboardShortcut(.defaultAction)
                }
            } else if let f = m.hangReport {
                Text(m.reportIsCrash ? LauncherModel.crashTitle(m.crashExe) : "진단을 개발자에게 보낼까요?")
                    .font(.system(size: 15, weight: .bold))
                if m.reportIsCrash {
                    Text("충돌한 곳을 진단 파일에 적어 뒀어요. 개발자에게 보낼까요? 넥슨 업데이트 뒤에 생긴 충돌이면 고치는 데 특히 도움이 돼요.")
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                Text("보내기를 누르면 브라우저에 GitHub 이슈 작성 화면이 열리고, 진단 파일(\(f.lastPathComponent))이 Finder에 보여요. 그 파일을 이슈 창에 끌어다 놓고 등록하면 돼요. GitHub 계정이 필요하고, 이슈는 누구나 볼 수 있어요.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Text((m.reportIsCrash
                      ? "진단에는 런처·런타임 버전, 몇몇 설정, 넥슨·게임 구성 요소 버전, 최근 실행 결과, 충돌한 위치(모듈 이름과 주소), 게임 기록의 오류 줄이 들어 있어요."
                      : "진단에는 런처·런타임 버전, 몇몇 설정, 넥슨·게임 구성 요소 버전, 최근 실행 결과, 굳은 순간의 스레드 상태가 들어 있어요.")
                     + " 맥 사용자 이름과 경로는 가려져 있고, 계정 정보는 들어 있지 않아요. 올리기 전에 '내용 보기'로 한 번 훑어보세요. 누르기 전에는 아무것도 보내지 않아요.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("내용 보기") { m.viewHangReport() }
                    Spacer()
                    Button("보내지 않기") { m.dismissHangReport() }
                    Button("보내기") { m.sendHangReport() }.keyboardShortcut(.defaultAction)
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("게임을 끄는 중이에요…").font(.system(size: 13))
                }
            }
        }
        .padding(20)
        .frame(width: 440, alignment: .leading)
    }
}

/// 최근 두 판이 연달아 꺼졌어요 (azurctl.sh live의 trouble, trouble_what, risky, trouble_at)
struct Trouble: Equatable {
    /// update: 마지막으로 잘 끝난 판 뒤로 구성 요소가 바뀌었어요, crash: 바뀐 건 없어요, safe: 안전하게 켜도 꺼졌어요
    let kind: String
    /// 바뀐 구성 요소 (game, unity, ngm, plug, …)
    let what: [String]
    /// 켜 둔 실험 설정 (cpu_limit, hdr, upscale, engine)
    let risky: [String]
    /// 마지막 판 시각. 닫은 알림을 기억할 때 써요
    let at: Int
}

/// 최근 두 판이 연달아 꺼졌을 때 런처 창에 뜨는 띠: 원인을 짚고 "안전하게 켜기"나 "문제 보고"를 권해요.
struct TroubleNotice: View {
    @EnvironmentObject var m: LauncherModel
    let t: Trouble

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(Self.text(t, engine: m.engine)).font(.callout).lineLimit(6).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .trailing, spacing: 5) {
                if t.kind != "safe" {
                    Button("안전하게 켜기") { m.playSafe() }
                        .controlSize(.small)
                        .disabled(m.acting || m.gameRunning || m.startBlockedReason != nil)
                        .help("AVX2, 세마포어 재사용, CPU 코어 수 제한, HDR, 업스케일을 이번 한 번만 빼고"
                              + (m.engine == "default" ? "" : ", 엔진도 이번만 기본 엔진으로 바꿔서")
                              + " 넥슨 플러그부터 새로 켜요. 저장된 설정은 그대로예요.")
                }
                Button("문제 보고") { m.report(); m.dismissTrouble() }.controlSize(.small)
                Button("닫기") { m.dismissTrouble() }.controlSize(.small)
            }
            .fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .foregroundStyle(.white)
        .frame(maxWidth: 640, alignment: .leading)
    }

    static let componentNames: [String: String] = [
        "game": "게임", "unity": "게임 엔진", "game_nugu": "게임 보안 모듈", "game_grap": "게임 보조 모듈",
        "plug": "넥슨 플러그", "plug_grap": "넥슨 플러그 보조 모듈", "ngm": "NGM", "ngm_sig": "NGM 보안(SIG)",
        "ngm_nugu": "NGM 보안 모듈", "runtime": "런타임", "engine": "엔진", "launcher": "런처",
    ]
    static let riskyNames: [String: String] = ["cpu_limit": "CPU 코어 수 제한", "hdr": "HDR", "upscale": "업스케일"]

    /// engine: 설정에서 고른 엔진 (risky에 engine이 있을 때 이름을 대요)
    static func text(_ t: Trouble, engine: String = "default") -> String {
        var changed: [String] = []
        for w in t.what { let n = componentNames[w] ?? w; if !changed.contains(n) { changed.append(n) } }
        let fixable = t.risky.filter { $0 != "engine" }.map { riskyNames[$0] ?? $0 }
        let changedNote = changed.isEmpty ? "" : " 마지막으로 잘 끝난 판과 비교해 바뀐 것: \(changed.joined(separator: ", "))."
        // 의심할 것: 켜 둔 실험 설정과 기본이 아닌 엔진. 안전하게 켜기는 둘 다 그 판만 빼요 (azurctl.sh engine_wanted)
        var suspects: [String] = []
        if !fixable.isEmpty { suspects.append("켜 둔 실험 설정(\(fixable.joined(separator: ", ")))") }
        if t.risky.contains("engine") { suspects.append("\(LauncherModel.engineTitle(engine)) 엔진") }
        let suspect = suspects.joined(separator: "이나 ")
        switch t.kind {
        case "safe":
            // 안전하게 켠 판인데 risky에 engine이 있으면: 기본 엔진의 파일을 받아 두지 않아서 엔진은 그대로 켠 판이에요
            if t.risky.contains("engine") {
                return "안전하게 켜도 게임이 연달아 꺼졌어요. 실험 설정은 뺐지만, 기본 엔진의 파일을 받아 두지 않아서 엔진은 그대로 켰어요.\(changedNote) 설정의 엔진 탭에서 기본 엔진으로 바꿔 켜 보고, 그래도 꺼지면 문제 보고로 알려 주세요."
            }
            return "안전하게 켜도 게임이 연달아 꺼졌어요. 실험 설정이나 엔진 때문은 아닌 것 같아요.\(changedNote) 문제 보고로 알려 주세요."
        case "update":
            return "게임이 연달아 꺼졌어요.\(changedNote) 넥슨 업데이트와 맞지 않는 거라면 런처를 고쳐야 해요. 문제 보고로 알려 주세요."
                + (suspect.isEmpty ? "" : " \(suspect) 때문인지는 안전하게 켜기로 가려 볼 수 있어요.")
        default:
            return "게임이 연달아 꺼졌어요. "
                + (suspect.isEmpty
                   ? "안전하게 켜기는 실험 설정(AVX2, 세마포어 재사용 등)을 이번만 빼고 켜요."
                   : "\(suspect) 때문일 수 있어요. 안전하게 켜기는 실험 설정을 이번만 빼고"
                     + (t.risky.contains("engine") ? " 기본 엔진으로" : "") + " 켜요.")
        }
    }
}

/// ⌃⌥⌘G 등록이 실패했는지 (AppDelegate가 적고 설정 창이 읽어요)
var quitHotKeyFailed = false

@main
struct AzurLauncherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = LauncherModel()

    init() {
        // 개발용: 굳음 창의 세 가지 모습을 그림 파일로 뽑고 끝내요 (화면에는 아무것도 띄우지 않아요).
        //   AZUR_RENDER_HANG=<폴더> "…/Azur Promilia Launcher.app/Contents/MacOS/…"
        if let dir = ProcessInfo.processInfo.environment["AZUR_RENDER_HANG"] {
            HangPromptView.renderSamples(to: URL(fileURLWithPath: dir))
            exit(0)
        }
    }

    var body: some Scene {
        WindowGroup("아주르 프로밀리아 런처", id: "main") {
            ContentView()
                .environmentObject(model)
                .onAppear {
                    appDelegate.deliver = { [weak model] url in model?.openPlugURL(url) }
                    appDelegate.onScreenshotKey = { [weak model] in model?.takeScreenshot(fromHotKey: true) }
                    appDelegate.onForceQuitKey = { [weak model] in model?.forceQuitGame(fromHotKey: true) }
                }
                // 게임 중에는 상태를 덜 자주 확인하니, 런처를 앞으로 가져오면 바로 한 번 확인해요.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await model.refreshRunning() }
                }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        // 메뉴 막대 아이콘: 상태를 보고 게임을 켜거나 끌 수 있어요 (설정에서 끌 수 있어요).
        // MenuBarExtra는 같은 값을 계속 다시 넣어요. 그대로 받으면 모델이 바뀐 걸로 알려서 화면이 끝없이 다시 그려져요.
        MenuBarExtra("아주르 프로밀리아", systemImage: "gamecontroller.fill",
                     isInserted: Binding(get: { model.menuBar }, set: { v in if model.menuBar != v { model.menuBar = v } })) {
            MenuBarContent().environmentObject(model)
        }
    }
}

/// 넥슨 플러그의 브라우저 로그인(구글, 애플 등)이 끝나면 Safari가 ngm:// (한국) 또는 nexonplug:// (일본)
/// 링크를 이 앱에 넘겨요. 맥용 넥슨 게임(메이플스토리 등)을 켜는 링크도 nexonplug://라서, 그건 맥용 넥슨 플러그로 돌려보내요 (MacNexonLink).
/// SwiftUI는 링크가 올 때마다 창을 새로 열어서, 링크 이벤트를 여기서 먼저 받아요.
/// 링크에 로그인 토큰이 들어 있어서 화면이나 기록에 남기지 않아요.
@MainActor
/// 런처는 응용 프로그램 폴더(/Applications 또는 ~/Applications)에 있어야 해요.
/// 다운로드 폴더나 DMG에서 바로 열면 macOS가 앱을 읽기 전용 임시 위치에서 돌려서(App Translocation)
/// 업데이트 버튼이 앱을 바꾸지 못하고, 넥슨 로그인 링크도 다른 사본으로 갈 수 있어요.
enum InstallLocation {
    static var current: URL { Bundle.main.bundleURL.resolvingSymlinksInPath() }
    static var isInApplications: Bool {
        let parent = current.deletingLastPathComponent().path
        return parent == "/Applications" || parent == NSHomeDirectory() + "/Applications"
    }

    /// 응용 프로그램 폴더 밖에서 켜졌으면 옮기고 다시 열어요. 옮기지 않으면 종료해요.
    /// (직접 빌드해 시험할 때: defaults write local.azur-promilia-launcher allowAnyLocation -bool true)
    static func requireApplicationsFolder() {
        guard !isInApplications, !UserDefaults.standard.bool(forKey: "allowAnyLocation") else { return }
        let alert = NSAlert()
        alert.messageText = "런처를 응용 프로그램 폴더로 옮길게요"
        alert.informativeText = """
        런처는 응용 프로그램 폴더에서 열어야 업데이트 버튼과 넥슨 로그인이 제대로 동작해요.

        지금 위치: \(current.deletingLastPathComponent().path)

        옮기면 응용 프로그램 폴더에서 다시 열려요. 설정과 게임은 그대로예요.
        """
        alert.addButton(withTitle: "옮기고 다시 열기")
        alert.addButton(withTitle: "종료")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { NSApp.terminate(nil); return }
        do {
            try moveAndRelaunch()
        } catch {
            let fail = NSAlert()
            fail.messageText = "응용 프로그램 폴더로 옮기지 못했어요"
            fail.informativeText = "\(error.localizedDescription)\n\nFinder에서 런처를 응용 프로그램 폴더로 끌어다 놓은 뒤 거기서 열어 주세요."
            fail.addButton(withTitle: "종료")
            fail.runModal()
            NSApp.terminate(nil)
        }
    }

    private static func moveAndRelaunch() throws {
        let fm = FileManager.default
        // /Applications에 쓸 수 없는 계정(관리자가 아님)이면 ~/Applications로
        var dir = URL(fileURLWithPath: "/Applications")
        if !fm.isWritableFile(atPath: dir.path) {
            dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let dest = dir.appendingPathComponent("Azur Promilia Launcher.app")
        let src = current
        if fm.fileExists(atPath: dest.path) {
            // 이미 있는 런처(예전 버전)가 켜져 있으면 먼저 꺼 달라고 해요. 꺼져 있으면 휴지통으로.
            if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                .contains(where: { $0.bundleURL?.resolvingSymlinksInPath() == dest.resolvingSymlinksInPath() }) {
                throw NSError(domain: "azur", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "응용 프로그램 폴더의 런처가 켜져 있어요. 그 런처를 종료한 뒤 다시 열어 주세요."])
            }
            try fm.trashItem(at: dest, resultingItemURL: nil)
        }
        try fm.copyItem(at: src, to: dest)
        // 받은 위치의 원본은 휴지통으로 (DMG나 읽기 전용 임시 위치면 그대로 둬요)
        if !src.path.hasPrefix("/Volumes/"), !src.path.contains("/AppTranslocation/"),
           fm.isWritableFile(atPath: src.deletingLastPathComponent().path) {
            try? fm.trashItem(at: src, resultingItemURL: nil)
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: dest, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pending: [String] = []
    /// 창이 뜨면 모델에 연결돼요. 링크로 앱이 처음 켜졌을 때는 그때까지 링크를 들고 있어요.
    var deliver: ((String) -> Void)? { didSet { flush() } }
    /// ⌘⇧9 (게임 스크린샷)이 눌리면 불려요.
    var onScreenshotKey: (() -> Void)?
    /// ⌃⌥⌘G (게임 강제 종료)가 눌리면 불려요.
    var onForceQuitKey: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var quitKeyRef: EventHotKeyRef?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURL(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        registerScreenshotHotKey()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        InstallLocation.requireApplicationsFolder()
        Self.publishDisplayHz()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in Self.publishDisplayHz() }
    }

    /// 주 화면의 주사율(MacBook Air는 60, ProMotion은 120). azurctl.sh가 AZUR_DISPLAY_HZ로 받아서,
    /// 저사양 엔진의 프레임 상한과 권장 설정의 FPS 고정값을 화면에 맞춰요. 모니터를 바꾸면 다시 알려 줘요.
    static var displayHz: Int { (NSScreen.main ?? NSScreen.screens.first)?.maximumFramesPerSecond ?? 0 }
    /// 주 화면(메뉴 막대가 있는 화면, 게임이 뜨는 곳)의 배율: Retina는 2, 일반 외장 모니터는 1. 모르면 0.
    /// azurctl.sh가 AZUR_DISPLAY_SCALE로 받아서, 1배 화면에서는 업스케일을 쓰지 않아요.
    static var displayScale: Int { Int(((NSScreen.screens.first ?? NSScreen.main)?.backingScaleFactor ?? 0).rounded()) }
    static func publishDisplayHz() {
        setenv("AZUR_DISPLAY_HZ", String(displayHz), 1)
        setenv("AZUR_DISPLAY_SCALE", String(displayScale), 1)
    }

    /// ⌘⇧9(스크린샷)와 ⌃⌥⌘G(게임 강제 종료)를 전역 단축키로 등록해요. 게임이 앞에 있어도 받아요.
    /// (Carbon 단축키라 손쉬운 사용 권한이 필요 없어요. ⌥⇧⌘Q는 macOS의 "바로 로그아웃"이라 피했어요.)
    private func registerScreenshotHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return noErr }
            let me = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let which = hk.id
            Task { @MainActor in
                if which == 2 { me.onForceQuitKey?() } else { me.onScreenshotKey?() }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: OSType(0x415A_5552), id: 1)   // 'AZUR'
        RegisterEventHotKey(UInt32(kVK_ANSI_9), UInt32(cmdKey | shiftKey), id, GetApplicationEventTarget(), 0, &hotKeyRef)
        let quitID = EventHotKeyID(signature: OSType(0x415A_5552), id: 2)
        let quitStatus = RegisterEventHotKey(UInt32(kVK_ANSI_G), UInt32(controlKey | optionKey | cmdKey), quitID, GetApplicationEventTarget(), 0, &quitKeyRef)
        // 다른 앱이 같은 키를 먼저 잡았으면 등록이 안 돼요. 설정 창에서 알려 줘요.
        quitHotKeyFailed = quitStatus != noErr
    }

    @objc func handleGetURL(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let url = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              ["ngm:", "nexonplug:"].contains(where: url.lowercased().hasPrefix) else { return }
        pending.append(url)
        flush()
    }

    private func flush() {
        guard let deliver, !pending.isEmpty else { return }
        let urls = pending
        pending = []
        urls.forEach(deliver)
    }
}

/// 넥슨 홈페이지는 맥에서 게임 시작을 누르면 nexonplug://?game=<게임 번호>@…&… 링크를 열어요 (platform.nexon.com/ngm/js/npf_ngm.js).
/// 원래 맥용 넥슨 플러그가 받는 링크인데, 이 런처도 nexonplug://를 등록해서 macOS가 이쪽으로 보낼 수 있어요 (이슈 #11).
enum MacNexonLink {
    /// 맥용 게임을 켜는 링크면 그 게임 번호
    static func gameCode(_ link: String) -> String? {
        guard link.lowercased().hasPrefix("nexonplug:"), let q = link.firstIndex(of: "?") else { return nil }
        for part in link[link.index(after: q)...].split(separator: "&") where part.lowercased().hasPrefix("game=") {
            let code = part.dropFirst(5).prefix { $0.isASCII && $0.isNumber }
            return code.isEmpty ? nil : String(code)
        }
        return nil
    }

    /// 이 런처가 켤 수 없는 게임의 링크인지 (2887: 아주르 프로밀리아)
    static func isOtherGame(_ link: String) -> Bool { gameCode(link).map { $0 != "2887" } ?? false }

    /// 맥용 넥슨 플러그 (넥슨의 Install_NexonPlug.pkg가 /Library/Application Support/Nexon/Plug에 깔아요)
    static let macPlugIDs = ["com.nexon.plug", "com.nexon.plug.helper"]

    /// 링크를 넘겨도 되는 맥용 넥슨 플러그. 링크에 로그인 토큰이 들어 있어서, 이름과 서명이 맞는 앱에만 넘겨요.
    static func macPlugApp(for url: URL) -> URL? {
        let ws = NSWorkspace.shared
        let handlers = ws.urlsForApplications(toOpen: url).filter { macPlugIDs.contains(Bundle(url: $0)?.bundleIdentifier ?? "") }
        return (handlers + ws.urlsForApplications(withBundleIdentifier: macPlugIDs[0])).first(where: isSignedMacPlug)
    }

    /// Apple이 발급한 인증서로 서명한 넥슨 플러그인지 (직접 서명했거나 이름만 같은 앱은 안 돼요)
    static func isSignedMacPlug(_ app: URL) -> Bool {
        let rule = "anchor apple generic and (" + macPlugIDs.map { "identifier \"\($0)\"" }.joined(separator: " or ") + ")"
        var code: SecStaticCode?, req: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &req) == errSecSuccess, let req else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), req) == errSecSuccess
    }
}

// MARK: - 모델

/// 아주르 프로밀리아 커뮤니티(forum.nexon.com/azurpromilia)의 고정 글. 넥슨 플러그 게임 화면의 소식과 같은 목록이에요.
struct NewsItem: Identifiable {
    let id: String        // 글 번호 (숫자만)
    let board: String     // 게시판 이름 (공지사항, 이벤트, …)
    let title: String
    let date: Date

    /// 공식 홈페이지의 그 글. 예전 포럼 주소(forum.nexon.com)는 이제 이벤트 페이지로 넘어가서 글이 안 열려요.
    /// 글 번호만 맞으면 어느 게시판 주소로도 열리지만, 위쪽 메뉴 표시가 맞도록 게시판을 골라요.
    var url: URL? {
        let section = board.contains("이벤트") ? "event" : board.contains("업데이트") ? "update" : board.contains("공지") ? "notice" : "chronicle"
        return URL(string: "https://azurpromilia.nexon.com/news/\(section)/\(id)")
    }
    var shortBoard: String { board == "공지사항" ? "공지" : board }
    var badgeColor: Color {
        if board.contains("공지") { return Color(hex: "#ffd166") }
        if board.contains("이벤트") { return Color(hex: "#7ee08a") }
        if board.contains("업데이트") || board.contains("점검") { return Color(hex: "#ff9a8a") }
        return Color(hex: "#a9d4ff")
    }
}


@MainActor
final class LauncherModel: ObservableObject {
    enum State { case checking, needsSetup, ready, noDrive }

    @Published var state: State = .checking
    @Published var running = false
    @Published var plugRunning = false
    @Published var gameRunning = false
    @Published var gameCPU = 0
    /// 게임이 쓰는 메모리 (MB)
    @Published var gameMem = 0
    /// 맥의 발열 상태 (macOS가 알려주는 4단계)
    @Published var thermal = ProcessInfo.processInfo.thermalState
    /// 플레이 시간 (초): 전체, 오늘, 최근 7일. azurctl.sh playtime 이 이 맥의 기록에서 계산해요.
    @Published var playTotal = 0
    @Published var playToday = 0
    @Published var playWeek = 0
    /// 게임시작을 누른 뒤 게임이 켜지기 전: "login"(넥슨 플러그 로그인 중), "ngm"(NGM이 게임을 켜는 중),
    /// "needlogin"(기다려도 로그인이 안 끝남: 넥슨 플러그에서 직접 로그인해야 해요), 아니면 "none"
    @Published var stage = "none"
    @Published var playAge = 0
    @Published var onBattery = false
    /// wineserver 없이 Wine 프로세스만 남은 상태 (멈춘 찌꺼기, CPU를 계속 쓸 수 있어요)
    @Published var stale = false
    /// 넥슨 플러그 실행/종료를 처리하는 중 (버튼을 두 번 누르지 않게)
    @Published var acting = false
    @Published var busy = false
    @Published var progress = ""
    // 처음 준비와 런타임 받기의 진행 (azurctl.sh의 "==> n/6 …", "받는 중: 이름", "@progress 받은 전체 이름", "@note 안내")
    @Published var setupStep = 0
    @Published var setupSteps = 6
    @Published var setupTitle = ""
    /// 진행 카드 제목 (처음 준비가 아닐 때: 런타임 고치기, 설치 위치 옮기기 …)
    @Published var setupHeading: String?
    @Published var setupNote: String?
    /// 처음 준비가 끝나고 메인 화면으로 넘어왔을 때 한 번 보여 줄 안내
    @Published var welcomeNote: String?
    /// 준비 화면에 보일 것: 처음 준비인지, 받아야 할 것 (azurctl.sh setup-plan)
    @Published var setupFresh = true
    @Published var setupNeed: [String] = ["runtime", "mono", "webview2", "plug", "ngm"]
    func loadSetupPlan() async {
        let (_, out) = await ctlRun("setup-plan", timeout: 60)
        for line in out.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("fresh=") { setupFresh = line.hasSuffix("1") }
            if line.hasPrefix("need=") { setupNeed = line.dropFirst(5).split(separator: " ").map(String.init) }
        }
    }
    @Published var setupStarted: Date?
    @Published var dlName = ""
    @Published var dlDone: Double = 0
    @Published var dlTotal: Double = 0
    @Published var dlRate: Double = 0          // 바이트/초 (부드럽게 평균)
    private var dlLast: (Date, Double)?
    /// 이 맥에서 게임이 아직 한 번도 안 켜졌어요 (live의 first=yes): 첫 실행은 파일을 받느라 느려요
    @Published var firstRun = false
    /// 게임 중 Metal 셰이더 컴파일러가 바빠요 (live의 shaders=yes)
    @Published var compilingShaders = false
    @Published var errorText: String?

    @Published var metalHud = false
    /// 프레임 기록 (frames): 게임 한 판의 프레임 시간과 GPU 시간을 남겨요. 켜면 Metal HUD도 함께 보여요.
    @Published var frameLog = false
    @Published var retina = false
    /// 업스케일 (DXMT의 MetalFX Spatial): "0" 끔, "1.5", "2". 켜면 Retina 모드는 스크립트가 꺼요.
    @Published var upscale = "0"
    /// 자동 HDR (런타임 p8의 DXMT). 밝은 부분을 SDR 흰색의 hdrPeak배까지 넓혀요.
    @Published var hdr = false
    @Published var hdrPeak = "4"
    @Published var leftCmdCtrl = false
    @Published var gameHangul = true
    @Published var gameMode = true
    @Published var gameModeForce = false
    /// 게임 모드를 강제로 켜는 도구(Xcode의 gamepolicyctl)가 이 맥에 있는지
    @Published var gameModeTool = false
    @Published var minimizePlug = true
    @Published var avx2 = true
    /// 세마포어 재사용 (런타임 p9). 0.5.2부터 기본 켜짐, 켠 채 굳으면 자동으로 꺼져요.
    @Published var semReuse = true
    /// 켠 채 굳어서 런처가 자동으로 껐어요 (live의 semoff=yes)
    @Published var semReuseAutoOff = false
    /// 메모리 장부 빠르게 (런타임 p13, 실험). 기본 꺼짐, 켠 채 굳거나 충돌하면 자동으로 꺼져요.
    @Published var vprotFast = false
    /// 켠 채 굳거나 충돌해서 런처가 자동으로 껐어요 (live의 vprotoff=yes)
    @Published var vprotFastAutoOff = false
    /// 시험 엔진의 실험을 켠 채 굳거나 충돌해서 런처가 다음 실행부터 껐어요 (live의 testoff=yes). 시험 엔진을 다시 고르면 다시 켜져요.
    @Published var testAutoOff = false
    @Published var afterGame = "restore"
    @Published var batteryFps = true
    @Published var menuBar = true { didSet { if menuBar != oldValue { save("menu_bar", menuBar) } } }
    @Published var screenshotKey = true
    /// ⌃⌥⌘G로 게임 강제 종료 (기본 켜짐)
    @Published var quitKey = true
    /// 게임에 알릴 CPU 코어 수 (0 = 전체). azurctl.sh가 WINENCPU로 넘겨요.
    @Published var cpuLimit = 0
    /// 엔진 (기본 "default" / 저사양 "lite" / 시험 "test" / DXMT 개발판 "dxmt"): 고른 것(engine)과 지금 깔린 것(engineInstalled).
    /// 엔진은 게임과 넥슨 플러그가 모두 꺼져 있을 때만 바꿔요.
    @Published var engine = "default"
    @Published var engineInstalled = "default"
    /// 지금 런타임에 깔 수 있는 엔진 (기본 말고)과 그 꾸러미 버전
    @Published var engineChoices: [String] = []
    @Published var engineRevs: [String: String] = [:]
    /// 이 맥에 권하는 엔진 (고성능 코어가 4개 이하이거나 메모리가 8GB 이하면 "lite"). 권하기만 하고 알아서 바꾸지 않아요.
    @Published var engineRecommend = "default"
    /// 엔진 받기 화면: 받을 파일이 있는 엔진을 골랐을 때 떠요. engineTarget이 nil이면 화면이 없어요.
    @Published var engineTarget: String?
    @Published var enginePackageBytes: Double = 0   // 엔진 꾸러미
    @Published var engineRuntimeBytes: Double = 0   // 기본 엔진의 파일을 꺼낼 런타임 압축 (받아 둔 것이 없을 때만)
    /// 엔진을 바꾸는 중: 받을 파일 확인부터 다 깔 때까지, 시험 엔진의 실험 다시 켜기도. 엔진 받기 화면은 이 값으로 진행을 보여 줘요.
    @Published var engineChanging = false
    @Published var engineError: String?
    /// 게임이나 넥슨 플러그를 지금 켜면 안 되는 까닭 (nil이면 켜도 돼요). 게임시작, 메뉴 막대, 안전하게 켜기, 넥슨 플러그 켜기가 모두 봐요.
    /// 엔진을 바꾸거나 런타임을 고치는 중에 켜면 반쯤 바뀐 파일로 켜지거나, 게임시작이 켜기 전에 하는 엔진 맞추기(engine_sync)와 겹쳐요.
    var startBlockedReason: String? {
        if engineChanging { return "엔진을 바꾸는 중이에요. 다 바뀐 뒤에 켜 주세요." }
        if engineTarget != nil { return "엔진 받기 화면이 떠 있어요. 다운로드하거나 취소한 뒤에 켜 주세요." }
        if busy { return "다른 작업을 하는 중이에요. 끝난 뒤에 켜 주세요." }
        return nil
    }
    /// 안전하게 켠 넥슨 플러그의 띠. engine: 설정의 엔진, safeEngine: 그때 깔린 엔진 (live의 safe_engine)
    static func safeSessionText(engine: String, safeEngine: String) -> String {
        let swapped = engine != "default" && safeEngine == "default"
        let note = engine == "default" || safeEngine == "none" ? ""
            : swapped ? " 엔진도 이번만 기본 엔진으로 켰어요."
            : " 기본 엔진의 파일을 받아 두지 않아서 엔진은 그대로예요."
        return "안전하게 켰어요: 실험 설정을 이번만 뺐어요.\(note) 넥슨 플러그를 끄면 다음부터는 원래 설정\(swapped ? "과 엔진" : "")으로 켜져요."
    }
    static func engineTitle(_ e: String) -> String {
        e == "lite" ? "저사양" : e == "test" ? "시험" : e == "dxmt" ? "DXMT 개발판" : e == "d3dmetal" ? "D3DMetal" : "기본"
    }
    /// 엔진 설명 (엔진 탭과 엔진 받기 화면이 같이 써요)
    static func engineAbout(_ e: String) -> String {
        switch e {
        case "lite":
            return "게임이 아니라 Wine과 그래픽 변환기 쪽 부담을 줄여요. 화면 주사율보다 많이 그리지 않고(MacBook Air는 60Hz라 60 FPS까지), 컨트롤러 입력도 주사율만큼만 게임에 전달해요. 게임 창이 하나도 안 보이는 동안(내려 뒀거나 다른 창에 다 가려졌을 때)은 프레임을 낮춰요: 1초 뒤부터 30 FPS, 1분 뒤부터 15 FPS이고, 창이 다시 보이면 바로 돌아와요(시험 창에서 안 보이는 창이 쓰는 CPU가 코어의 45% → 첫 1분은 15%, 그 뒤 8%). 로딩 때는 텍스처를 16MB씩 나눠 GPU로 보내서 업로드용 메모리가 한꺼번에 불어나지 않아요(시험 창에서 텍스처 340MB를 한 번에 만들 때 그래픽 메모리 최대 695MB → 439MB). 그래픽 변환기가 텍스처 내용을 올릴 자리를 못 잡으면 그 텍스처를 올리지 않고 넘어가던 것도 다시 올리게 했어요(시험 프로그램에서 3,000장을 한 번에 만들면 5줄이 틀리게 올라가던 것이 0줄, 업로드용 메모리를 한 번 못 받게 만들면 그 뒤로 되풀이해서 빠지던 것이 0줄. 실제 게임에서 화면이 달라지는지는 아직 확인하지 못했어요). M5 Pro에서 컨트롤러를 연결하고 재니 FPS는 그대로였고(75) CPU가 코어의 약 16% 줄었어요. 코어나 메모리가 적은 맥의 실제 게임에서 FPS나 로딩이 나아지는지는 아직 확인하지 못했어요."
        case "test":
            return "개발 중인 변경을 기본 엔진보다 먼저 켜 보는 엔진이에요. 지금은 게임이 시간을 잴 때(QueryPerformanceCounter) Wine을 거치지 않고 바로 계산해요. 게임 메인 스레드 시간의 1% 안팎이라 FPS 차이는 거의 없을 거예요. 켠 채 게임이 굳거나 충돌하면 다음 실행부터 실험을 꺼요. 전에 켜던 두 가지(장치 읽기와 화면 정보 확인을 빠르게)는 실제 게임에서 차이가 없어서 뺐어요."
        case "dxmt":
            return "그래픽 변환기(DXMT)만 정식판 0.80 대신 개발 중인 최신판으로 바꿔요. Wine 쪽은 기본 엔진과 같아요. 0.80 뒤에 들어간 그래픽 쪽 고침이 들어 있어서 맥에 따라 더 잘 돌 수도, 화면이 깨지거나 꺼질 수도 있어요. 같은 조건의 시험 창에서는 FPS가 기본 엔진과 같았어요. 실제 게임은 M5 Pro 한 대에서만 해 봤어요. 이상하면 기본으로 돌아오세요."
        case "d3dmetal":
            return "그래픽 변환기를 DXMT 대신 Apple Game Porting Toolkit의 D3DMetal로 바꿔요. 직접 받은 GPTK 파일을 이 맥에서만 써요. Wine 쪽은 기본 엔진과 같아요. HDR, 업스케일, 프레임 제한 같은 DXMT 기능은 이 엔진에서 듣지 않아요. 시험 창에서만 확인했고 실제 게임에서는 아직 안 돌려 봤어요."
        default:
            return "지금까지 쓰던 엔진이에요. 문제가 생기면 이 엔진으로 돌아오세요."
        }
    }
    /// 이 맥에서 가장 빠른 코어 묶음의 개수 (hw.perflevel0: M1~M4는 고성능 코어, M5는 슈퍼 코어)
    static let fastCores: Int = {
        var n: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &n, &size, nil, 0) == 0, n > 0 { return Int(n) }
        return ProcessInfo.processInfo.processorCount
    }()
    /// 게임이 굳었다고 감시가 알려 줌 (live의 hang=yes)
    @Published var gameHung = false
    /// 강제 종료 결과 띠
    @Published var forceQuitNote: String?
    @Published private(set) var forceQuitting = false
    /// 굳은 게임을 60초 뒤 자동으로 끌지 (설정 auto_quit)
    @Published var autoQuit = true
    /// 굳음 확인 창이 떠 있는지, 자동 종료까지 남은 초(자동 종료를 껐으면 nil)
    @Published var hangAskOpen = false
    @Published var hangCountdown: Int?
    /// 보낼지 물어볼 진단 파일
    @Published var hangReport: URL?
    /// 보낼지 물어볼 진단이 충돌 진단인지 (아니면 굳음 진단). 충돌 진단은 게임 감시가 남겨요 (live의 crash)
    @Published var reportIsCrash = false
    /// 충돌한 프로그램 (live의 crash_exe)
    @Published var crashExe = ""
    /// 이미 물어본 충돌 진단 (같은 걸 또 묻지 않게)
    private var crashAsked = ""
    /// 최근 두 판이 연달아 꺼졌어요 (live의 trouble). 닫으면 그 판에는 다시 띄우지 않아요.
    @Published var trouble: Trouble?
    /// 지금 넥슨 플러그를 "안전하게 켜기"로 켰어요 (live의 safe=yes)
    @Published var safeSession = false
    /// 그때 깔려 있던 엔진 (live의 safe_engine). 기본 엔진의 파일을 받아 두지 않았으면 설정의 엔진 그대로예요
    @Published var safeEngine = "none"
    private var hangTimer: Timer?
    private var hangWaited = false
    /// 넥슨 플러그 파일을 되살렸다는 띠 (azurctl.sh가 "되살렸어요"를 알리면)
    @Published var plugFixNote: String?
    @Published var autoPlay = false
    /// 넥슨 플러그 게임 화면과 같은 그림 (background, game_logo, game_banner). 넥슨 공개 API에서 받아 이 맥에만 저장해요.
    @Published var art: [String: NSImage] = [:]
    /// 넥슨이 그 그림에 맞춰 정한 색 (그림이 바뀌면 같이 바뀌어요)
    @Published private var artColor: Color?
    static let videoColor = Color(hex: "#21639a")
    /// 하단 바와 그림 아래쪽의 색. 넥슨의 색은 넥슨 그림에 맞춘 거라 영상이 배경일 때는 쓰지 않아요.
    var keyColor: Color { showsSiteArt ? Self.videoColor : (artColor ?? Self.videoColor) }
    /// 배경으로 넥슨 플러그 그림 대신 공식 사이트 영상을 쓸지 (기본은 그림)
    @AppStorage("siteVideoBackground") var videoBackground = false
    var showsSiteArt: Bool { videoBackground && siteStill != nil }
    /// 런처 디스코드 서버 초대 링크
    static let discordURL = URL(string: "https://discord.gg/y9mxJv2ctT")!
    /// 공식 사이트(azurpromilia.jp) 첫 화면 영상. 처음 한 번 공식 사이트에서 받아 cache/art/site에만 둬요 (저장소·릴리스에는 없어요).
    static let siteVideoURL = "https://webusstatic.yo-star.com/azurpromilia-jp/azurpromilia-jp-official-2026/prod/azurpromiliajpofficial2026/assets/video-DV-GyjAY.mp4"
    @Published var siteVideo: URL?
    /// 영상의 첫 장면 (준비·업데이트 화면의 배경, 영상 파일을 바꾸는 동안)
    @Published var siteStill: NSImage?
    var backgroundArt: NSImage? { showsSiteArt ? siteStill : art["background"] }
    var siteArtDir: URL { appHome.appendingPathComponent("cache/art/site") }

    @Published private(set) var loadingSiteArt = false
    @Published private(set) var videoFailed = false
    /// 영상을 배경으로 켰을 때만 불러요 (안 쓰면 받지 않아요)
    func loadSiteArt() async {
        if loadingSiteArt || siteVideo != nil { return }
        loadingSiteArt = true
        videoFailed = false
        defer {
            loadingSiteArt = false
            videoFailed = siteVideo == nil
        }
        let dir = siteArtDir, fm = FileManager.default
        let video = dir.appendingPathComponent("hero.mp4"), still = dir.appendingPathComponent("hero.jpg")
        let urlFile = dir.appendingPathComponent("hero.url")
        func show() async {
            if !fm.fileExists(atPath: still.path) {
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: video))
                g.maximumSize = CGSize(width: 1920, height: 1080)
                guard let (cg, _) = try? await g.image(at: .zero) else { return }
                let rep = NSBitmapImageRep(cgImage: cg)
                try? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])?.write(to: still)
            }
            siteStill = NSImage(contentsOf: still)
            siteVideo = video
        }
        // 받아 둔 영상이 있으면 먼저 보여줘요
        let hadVideo = fm.fileExists(atPath: video.path)
        if hadVideo { await show() }
        // 공식 사이트가 영상 파일 이름을 바꾸면 따라가요. 일주일에 한 번 사이트에서 지금 주소를 찾아보고,
        // 못 찾으면 전에 찾은 주소(없으면 위의 주소)를 그대로 써요.
        let d = UserDefaults.standard
        if Date().timeIntervalSince1970 - d.double(forKey: "siteVideoChecked") > 7 * 86400 {
            let found = await Self.discoverSiteVideo()
            if let found { d.set(found, forKey: "siteVideoFound") }
            // 못 찾았으면 하루 뒤에 다시 찾아요 (켤 때마다 사이트를 뒤지지 않게)
            d.set(Date().timeIntervalSince1970 - (found == nil ? 6 * 86400 : 0), forKey: "siteVideoChecked")
        }
        let wanted = d.string(forKey: "siteVideoFound") ?? Self.siteVideoURL
        if hadVideo && (try? String(contentsOf: urlFile, encoding: .utf8)) == wanted { return }
        // 새 주소에서 못 받으면 받아 둔 영상을 그대로 써요 (지우지 않아요)
        guard let tmp = await Self.downloadVideo(wanted) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        siteVideo = nil   // 재생 중인 파일을 바꾸기 전에 내려요
        try? fm.removeItem(at: video)
        try? fm.removeItem(at: still)
        guard (try? fm.moveItem(at: tmp, to: video)) != nil else { return }
        try? wanted.write(to: urlFile, atomically: true, encoding: .utf8)
        await show()
    }
    private static func downloadVideo(_ s: String) async -> URL? {
        guard let u = URL(string: s), let (tmp, resp) = try? await URLSession.shared.download(from: u),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              (http.mimeType ?? "").hasPrefix("video/") else { return nil }
        return tmp
    }

    /// 공식 사이트 첫 화면이 지금 쓰는 영상 주소를 찾아요. 사이트는 영상 이름을 스크립트 조각 안에 적어 두기 때문에
    /// 첫 화면 → 스크립트 → 그 스크립트가 부르는 조각 순서로 따라가며 "video-….mp4"를 찾아요 (같은 자산 폴더 안에서만, 최대 120개).
    static func discoverSiteVideo() async -> String? {
        func text(_ s: String) async -> String? {
            guard let u = URL(string: s) else { return nil }
            var req = URLRequest(url: u, timeoutInterval: 15)
            req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200, data.count < 4_000_000 else { return nil }
            return String(data: data, encoding: .utf8)
        }
        func matches(_ pattern: String, _ body: String) -> [String] {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
            return re.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap {
                Range($0.range, in: body).map { String(body[$0]) }
            }
        }
        guard let page = await text("https://azurpromilia.jp/"),
              let first = matches(#"https://webusstatic\.yo-star\.com/[A-Za-z0-9_./-]+/assets/[A-Za-z0-9_.-]+\.js"#, page).first,
              let slash = first.range(of: "/", options: .backwards) else { return nil }
        let base = String(first[..<slash.upperBound])
        let videoPattern = NSRegularExpression.escapedPattern(for: base) + #"video-[A-Za-z0-9_-]+\.mp4"#
        var queue = matches(NSRegularExpression.escapedPattern(for: base) + #"[A-Za-z0-9_.-]+\.js"#, page)
        var seen = Set(queue), fetched = 0
        while !queue.isEmpty, fetched < 120 {
            // 첫 화면 조각(Index-…)을 먼저 봐요. 영상 이름이 거기 있어요.
            let i = queue.firstIndex { $0.dropFirst(base.count).hasPrefix("Index-") } ?? 0
            let u = queue.remove(at: i)
            fetched += 1
            guard let body = await text(u) else { continue }
            if let v = matches(videoPattern, body).first { return v }
            for name in matches(#"[A-Za-z0-9_-]+-[A-Za-z0-9_-]{8}\.js"#, body) where seen.insert(base + name).inserted {
                queue.append(base + name)
            }
        }
        return nil
    }
    /// 커뮤니티 고정 글 (최신 순)
    @Published var news: [NewsItem] = []
    @Published var newsFailed = false
    private var autoPlayed = false
    @Published var customFps = false
    @Published var fps = "60"
    /// 게임 통신을 보낼 HTTP 프록시 (켜기, 호스트:포트)
    @Published var httpProxy = false
    @Published var httpProxyHost = ""

    // 다운로드 상태 (none|downloading|stalled|stopped|installed)
    @Published var downloadState = "none"
    @Published var gameGB = "0.0"
    // 새 버전
    @Published var newVersion: String?
    @Published var newVersionURL: URL?
    /// 새 버전 릴리스의 바뀐 점(릴리스 노트의 "바뀐 점" 부분), 업데이트 zip 크기(바이트)
    @Published var newVersionNotes = ""
    /// 지금 버전 뒤로 나온 릴리스들의 "다시 받는 것" 가운데 실제로 받는 줄 (없으면 빈 목록)
    @Published var newVersionDownloads: [String] = []
    /// 그 릴리스들이 모두 "다시 받는 것"을 적어 두었는지 (그래야 "더 받을 것은 없어요"라고 말할 수 있어요)
    @Published var newVersionDownloadsKnown = false
    @Published var newVersionBytes: Double = 0
    /// 업데이트 화면 (무엇이 바뀌는지, 무엇을 받는지 보여 주고 업데이트를 눌러야 시작)
    @Published var showUpdate = false
    /// 업데이트 버튼을 눌러 새 런처를 받고 검사하는 중
    @Published var updating = false
    /// 업데이트하지 못한 까닭. 있으면 "받으러 가기"로 바꿔 보여 줘요.
    @Published var updateError: String?
    /// 업데이트한 뒤 처음 켜졌을 때 창 위에 보여 주는 결과 (알림 창은 창이 뜨기 전이라 안 떠서 띠로 보여 줘요)
    @Published var updateDone: String?
    /// 업데이트할 때 남겨 둔 이전 런처의 버전 (있으면 설정에서 되돌릴 수 있어요)
    @Published var previousVersion: String?
    /// 설정의 "지금 확인" 결과 한 줄 (확인 중이면 "확인하는 중…")
    @Published var updateCheckNote: String?
    // 알림 창
    @Published var notice: String?

    let repo = "SELCORE/azur-promilia-launcher"
    let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private var loading = false
    private var pollTask: Task<Void, Never>?
    private var staleCount = 0

    let ctl = (Bundle.main.resourceURL ?? URL(fileURLWithPath: Bundle.main.bundlePath))
        .appendingPathComponent("azurctl.sh").path
    var appHome: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Azur Promilia Launcher")
    }

    init() {
        consumeUpdateResult()
        loadPreviousVersion()
        // 상태 확인은 한 줄로 차례대로 돌려요. 앞의 확인이 끝나기 전에 다음 확인이 겹쳐 쌓이지 않아요.
        pollTask = Task { [weak self] in
            await self?.refresh()
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                // 설치 위치 드라이브가 빠져 있으면 다시 꽂혔는지만 봐요
                if self.state == .noDrive { await self.refresh(); tick += 1; continue }
                // 설치 위치를 옮기는 동안에는 상태 확인을 쉬어요 (옮기는 폴더에 파일을 쓰지 않게)
                if self.busy && self.setupHeading == "설치 위치 옮기기" { continue }
                // 게임 중에는 덜 자주 봐요 (상태는 15초, 다운로드는 1분에 한 번). 게임이 켜지고 꺼지는 일은
                // azurctl.sh의 감시가 따로 챙기고, 런처를 앞으로 가져오면 바로 다시 확인해요.
                if self.gameRunning && tick % 3 != 0 { tick += 1; continue }
                await self.refreshRunning(background: true)
                if tick % (self.gameRunning ? 12 : 3) == 0 { await self.refreshDownload(background: true) }   // 다운로드 상태는 15초에 한 번
                if tick % 12 == 6 { await self.refreshPlayTime() }   // 플레이 시간은 1분에 한 번
                if tick % 720 == 719 { await self.loadNews() }      // 소식은 한 시간에 한 번
                if tick % 4320 == 4319 { await self.checkForUpdate() }   // 새 버전은 6시간에 한 번
                tick += 1
            }
        }
        Task { await checkForUpdate() }
        Task { await loadArt() }
        if videoBackground { Task { await loadSiteArt() } }
        Task { await refreshPlayTime() }
        Task { await loadNews() }
    }

    /// bash로 명령을 실행해요. onLine이 있으면 한 줄씩 넘겨줘요.
    /// - timeout: 이 시간(초)이 지나도 안 끝나면 멈춰요. nil이면 끝날 때까지 기다려요(준비처럼 오래 걸리는 일).
    /// 스크립트가 띄운 Wine/wineserver가 출력 파이프를 물고 있어도, 스크립트가 끝나면 기다리지 않고 돌아와요.
    /// - background: 주기적인 상태 확인처럼 급하지 않은 일은 백그라운드 우선순위로 돌려요. 효율 코어에서만 돌아서,
    ///   고성능 코어가 4개뿐인 맥에서 게임이 쓸 코어를 건드리지 않아요 (이렇게 띄운 것의 자식도 같아요).
    nonisolated func shell(_ args: [String], timeout: TimeInterval? = 30, background: Bool = false,
                           onLine: (@Sendable (String) -> Void)? = nil) async -> (Int32, String) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                let taskpolicy = "/usr/sbin/taskpolicy"
                if background, FileManager.default.isExecutableFile(atPath: taskpolicy) {
                    p.executableURL = URL(fileURLWithPath: taskpolicy)
                    p.arguments = ["-b", "/bin/bash"] + args
                } else {
                    p.executableURL = URL(fileURLWithPath: "/bin/bash")
                    p.arguments = args
                }
                p.standardInput = FileHandle.nullDevice
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                let lock = NSLock()
                var out = Data()
                let eof = DispatchSemaphore(value: 0)
                pipe.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    if d.isEmpty { h.readabilityHandler = nil; eof.signal(); return }
                    lock.lock(); out.append(d); lock.unlock()
                    if let onLine {
                        let s = String(decoding: d, as: UTF8.self)
                        for line in s.split(whereSeparator: \.isNewline) where !line.isEmpty { onLine(String(line)) }
                    }
                }
                do { try p.run() } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    cont.resume(returning: (-1, "실행하지 못했어요: \(error.localizedDescription)"))
                    return
                }
                var timedOut = false
                if let timeout {
                    let deadline = Date().addingTimeInterval(timeout)
                    while p.isRunning && Date() < deadline { usleep(50_000) }
                    if p.isRunning {
                        timedOut = true
                        p.terminate()
                        usleep(500_000)
                        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
                    }
                }
                p.waitUntilExit()
                _ = eof.wait(timeout: .now() + 1)   // 남은 출력은 1초만 기다려요
                pipe.fileHandleForReading.readabilityHandler = nil
                lock.lock(); let all = out; lock.unlock()
                var text = String(decoding: all, as: UTF8.self)
                if timedOut { text += "\n시간이 너무 오래 걸려서 멈췄어요. 다시 해 보고, 계속 그러면 문제 보고를 눌러 주세요." }
                cont.resume(returning: (timedOut ? -2 : p.terminationStatus, text))
            }
        }
    }

    func ctlRun(_ args: String..., timeout: TimeInterval? = 30) async -> (Int32, String) {
        await shell([ctl] + args, timeout: timeout)
    }

    /// 주기적인 상태 확인용: 백그라운드 우선순위로 돌려요.
    func ctlPoll(_ args: String...) async -> (Int32, String) {
        await shell([ctl] + args, timeout: 30, background: true)
    }

    func refresh() async {
        let (_, code) = await ctlRun("status-code")
        switch code.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "ready": state = .ready
        case "nodrive": state = .noDrive
        default: state = .needsSetup
        }
        if state == .noDrive { await loadHomeInfo(); return }
        if state == .needsSetup && !busy { await loadSetupPlan() }
        await loadSettings()
        await refreshRunning()
        // 런처를 열면 바로 게임 시작 (설정), 앱을 연 처음 한 번만
        // 응용 프로그램 폴더 밖에서 켜졌으면(옮기기 안내 중) 바로 시작하지 않아요
        let placed = InstallLocation.isInApplications || UserDefaults.standard.bool(forKey: "allowAnyLocation")
        if !autoPlayed, autoPlay, placed, state == .ready, !running, startBlockedReason == nil {
            autoPlayed = true
            play()
        }
        autoPlayed = true
    }

    /// 넥슨 플러그가 게임 화면에 쓰는 그림과 색을 넥슨 공개 API에서 받아요 (넥슨 플러그와 같은 요청).
    /// 받은 그림은 ~/Library/Application Support/Azur Promilia Launcher/cache/art에만 두고, 바뀌었을 때만 다시 받아요.
    func loadArt() async {
        let dir = appHome.appendingPathComponent("cache/art")
        let keys = ["background", "game_logo", "game_banner"]
        for k in keys where art[k] == nil {
            if let img = NSImage(contentsOf: dir.appendingPathComponent(k)) { art[k] = img }
        }
        if let c = try? String(contentsOf: dir.appendingPathComponent("key_color"), encoding: .utf8) { artColor = Color(hex: c) }
        guard let api = URL(string: "https://public.api.nexon.com/nexonplug/sdkapi/contents/nx-plug/v2/game/2887") else { return }
        var req = URLRequest(url: api)
        req.setValue("nx-plug", forHTTPHeaderField: "client-type")
        req.setValue("2514", forHTTPHeaderField: "gid")       // 넥슨 플러그의 서비스 번호
        req.setValue("ko_KR", forHTTPHeaderField: "locale")
        req.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [String: Any],
              let images = result["images"] as? [String: Any] else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 색은 배경 그림에 맞춘 거라 그 그림이 있을 때 같이 바꿔요
        func useColor() {
            guard let c = result["key_color"] as? String, c.hasPrefix("#"), c.count == 7 else { return }
            artColor = Color(hex: c)
            try? c.write(to: dir.appendingPathComponent("key_color"), atomically: true, encoding: .utf8)
        }
        for k in keys {
            guard let s = images[k] as? String, let u = URL(string: s), u.scheme == "https" else { continue }
            let urlFile = dir.appendingPathComponent(k + ".url")
            if (try? String(contentsOf: urlFile, encoding: .utf8)) == s, art[k] != nil {
                if k == "background" { useColor() }
                continue
            }
            guard let (d, resp) = try? await URLSession.shared.data(from: u),
                  (resp as? HTTPURLResponse)?.statusCode == 200, let img = NSImage(data: d) else { continue }
            try? d.write(to: dir.appendingPathComponent(k))
            try? s.write(to: urlFile, atomically: true, encoding: .utf8)
            art[k] = img
            if k == "background" { useColor() }
        }
    }

    /// 커뮤니티 고정 글을 넥슨 공개 API에서 받아요 (넥슨 플러그 게임 화면과 같은 요청, 로그인 정보 없음).
    /// 마지막으로 받은 목록은 cache/news.json에 두고, 받기 전이나 인터넷이 없을 때 그걸 보여 줘요.
    func loadNews() async {
        let cache = appHome.appendingPathComponent("cache/news.json")
        if news.isEmpty, let d = try? Data(contentsOf: cache), let items = Self.parseNews(d), !items.isEmpty { news = items }
        guard let api = URL(string: "https://public.api.nexon.com/nexonplug-cache/community/community/621/stickyThreadsV2?alias=azurpromilia") else { return }
        var req = URLRequest(url: api)
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let items = Self.parseNews(data), !items.isEmpty else {
            newsFailed = news.isEmpty
            return
        }
        news = items
        newsFailed = false
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cache, options: .atomic)
    }

    nonisolated static func parseNews(_ data: Data) -> [NewsItem]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["stickyThreads"] as? [[String: Any]] else { return nil }
        func text(_ v: Any?) -> String? { (v as? String) ?? (v as? NSNumber)?.stringValue }
        var items: [NewsItem] = []
        for t in list {
            guard let id = text(t["threadId"]), !id.isEmpty, id.allSatisfy(\.isNumber),
                  let raw = text(t["title"]) else { continue }
            let board = text(t["boardTitle"]) ?? text(t["headlineName"]) ?? ""
            let secs = Double(text(t["createDate"]) ?? "") ?? 0
            var title = cleanTitle(raw)
            if let bar = title.firstIndex(of: "|"),
               title[..<bar].trimmingCharacters(in: .whitespaces) == board,
               !title[title.index(after: bar)...].trimmingCharacters(in: .whitespaces).isEmpty {
                title = title[title.index(after: bar)...].trimmingCharacters(in: .whitespaces)
            }
            items.append(NewsItem(id: id, board: board, title: title, date: Date(timeIntervalSince1970: secs)))
        }
        return items.sorted { $0.date > $1.date }
    }

    /// "&lt;바니 페스타&gt;" 같은 제목을 "<바니 페스타>"로 정리하고 이모지를 빼요.
    nonisolated static func cleanTitle(_ s: String) -> String {
        var t = s
        for (k, v) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#039;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        // 이모지는 모두 빼요 (숫자, #, * 같은 글자는 남겨요)
        t = String(String.UnicodeScalarView(t.unicodeScalars.map { u -> Unicode.Scalar in
            let pr = u.properties
            let emoji = pr.isEmojiPresentation || (pr.isEmoji && u.value >= 0x2000) || u.value == 0xFE0F || u.value == 0x200D
                || (0x1F3FB...0x1F3FF).contains(u.value) || (0xE0020...0xE007F).contains(u.value)
            return emoji ? " " : u
        }))
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func refreshRunning(background: Bool = false) async {
        let (_, r) = background ? await ctlPoll("live") : await ctlRun("live")
        var kv: [String: String] = [:]
        for part in r.split(whereSeparator: { $0 == " " || $0.isNewline }) {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            if pair.count == 2 { kv[pair[0]] = pair[1] }
        }
        let s = kv["running"] ?? "no"
        running = s == "yes"
        plugRunning = kv["plug"] == "yes"
        gameRunning = kv["game"] == "yes"
        gameHung = gameRunning && kv["hang"] == "yes"
        if gameHung {
            if !hangAskOpen && !hangWaited && !forceQuitting { startHangAsk() }
        } else {
            hangWaited = false
            if hangAskOpen { stopHangAsk() }   // 다시 움직이거나 꺼졌어요
        }
        firstRun = kv["first"] == "yes"
        semReuseAutoOff = kv["semoff"] == "yes"
        vprotFastAutoOff = kv["vprotoff"] == "yes"
        testAutoOff = kv["testoff"] == "yes"
        safeSession = kv["safe"] == "yes"
        safeEngine = kv["safe_engine"] ?? "none"
        // 충돌: 감시가 진단을 남겼으면 보낼지 물어요. 답하면 crash-seen으로 표시를 지워요.
        if let name = kv["crash"], name != "none", name != crashAsked, hangReport == nil, !hangAskOpen, !forceQuitting, !gameRunning {
            let f = appHome.appendingPathComponent("logs").appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: f.path) {
                crashAsked = name
                crashExe = kv["crash_exe"] ?? ""
                reportIsCrash = true
                hangReport = f
                syncHangPanel()
            }
        }
        let t = Self.parseTrouble(kv)
        if t != trouble { trouble = t }
        compilingShaders = gameRunning && kv["shaders"] == "yes"
        gameCPU = Int(kv["game_cpu"] ?? "0") ?? 0
        gameMem = Int(kv["game_mem"] ?? "0") ?? 0
        thermal = ProcessInfo.processInfo.thermalState
        onBattery = kv["battery"] == "yes"
        stage = kv["stage"] ?? "none"
        playAge = Int(kv["play_age"] ?? "0") ?? 0
        // 켜거나 끄는 순간에도 잠깐 stale로 보일 수 있어서, 두 번 연속일 때만 알려요.
        staleCount = s == "stale" ? staleCount + 1 : 0
        stale = staleCount >= 2 && !acting
    }

    func refreshDownload(background: Bool = false) async {
        guard state == .ready else { return }
        let (_, out) = background ? await ctlPoll("download-status") : await ctlRun("download-status")
        for part in out.split(whereSeparator: { $0 == " " || $0.isNewline }) {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            if kv[0] == "state" { downloadState = kv[1] }
            if kv[0] == "game_gb" { gameGB = kv[1] }
        }
    }

    /// GitHub 릴리스에서 이 앱보다 새 버전(v로 시작하는 태그)이 있는지 봐요.
    /// 설정의 "지금 확인": 바로 확인하고 결과를 한 줄로 남겨요.
    func checkNow() {
        updateCheckNote = "확인하는 중…"
        Task {
            await checkForUpdate()
            if let v = newVersion { updateCheckNote = "새 버전 v\(v)이 있어요." }
            else if updateCheckNote == "확인하는 중…" { updateCheckNote = "최신 버전이에요." }
        }
    }

    func checkForUpdate() async {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=15") else { return }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        // 지금 버전보다 새 앱 릴리스를 모두 모아요 (목록은 최근 것부터). 버전을 건너뛰어도 그 사이에 바뀐 점과
        // 다시 받는 것을 놓치지 않게요.
        let newer: [(version: String, body: String)] = list.compactMap { rel in
            guard let tag = rel["tag_name"] as? String, tag.hasPrefix("v"), (rel["draft"] as? Bool) != true else { return nil }
            let v = String(tag.dropFirst())
            return isNewer(v, than: appVersion) ? (v, rel["body"] as? String ?? "") : nil
        }
        for rel in list {
            guard let tag = rel["tag_name"] as? String, tag.hasPrefix("v"),
                  (rel["draft"] as? Bool) != true else { continue }
            let v = String(tag.dropFirst())
            if isNewer(v, than: appVersion) {
                newVersion = v
                newVersionURL = URL(string: rel["html_url"] as? String ?? "")
                let notes = Self.releaseNotes(newer)
                newVersionNotes = notes.text
                newVersionDownloads = notes.downloads
                newVersionDownloadsKnown = notes.known
                let assets = rel["assets"] as? [[String: Any]] ?? []
                newVersionBytes = (assets.first { ($0["name"] as? String) == "Azur-Promilia-Launcher.zip" }?["size"] as? NSNumber)?.doubleValue ?? 0
                // 런처를 열었을 때 새 버전이 있으면 업데이트 화면을 한 번 띄워요 (버전마다 한 번, 게임 중이 아닐 때)
                if UserDefaults.standard.string(forKey: "updateScreenShown") != v, !gameRunning, state != .needsSetup {
                    UserDefaults.standard.set(v, forKey: "updateScreenShown")
                    showUpdate = true
                }
            }
            return   // 가장 최근 앱 릴리스만 비교해요
        }
    }

    /// 게임 강제 종료 (⌃⌥⌘G, "게임 끄기"): 진단을 남기고 게임과 Wine을 꺼요. 맥을 다시 켜지 않아도 돼요.
    func forceQuitGame(fromHotKey: Bool = false) {
        if fromHotKey && !quitKey { return }
        guard gameRunning || running else { return }
        // 버튼과 단축키를 연달아 눌러도 한 번만 꺼요 (두 번 돌면 진단도 두 개 남아요)
        guard !forceQuitting else { return }
        forceQuitting = true
        stopHangAsk()
        forceQuitNote = "게임을 끄는 중이에요…"
        NSApp.activate(ignoringOtherApps: true)
        Task {
            let (_, out) = await ctlRun("force-quit", timeout: 60)
            let line = out.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            forceQuitNote = line.isEmpty ? "게임을 껐어요." : line + " (기록 폴더)"
            gameHung = false
            forceQuitting = false
            // 진단이 남았으면 개발자에게 보낼지 물어요
            if let r = line.range(of: #"hang-[0-9]+-[0-9]+\.txt"#, options: .regularExpression) {
                let f = appHome.appendingPathComponent("logs").appendingPathComponent(String(line[r]))
                if FileManager.default.fileExists(atPath: f.path) { reportIsCrash = false; hangReport = f }
            }
            syncHangPanel()
            await refreshRunning()
        }
    }

    // ---- 게임이 굳었을 때: 끌지 묻고, 답이 없으면 60초 뒤 자동으로 끄고, 진단을 보낼지 물어요 ----

    /// 굳음 확인 창을 띄워요. 자동 종료가 켜져 있으면 60초를 세요.
    func startHangAsk() {
        guard !hangAskOpen, !forceQuitting else { return }
        hangAskOpen = true
        hangCountdown = autoQuit ? Self.hangAutoQuitSeconds : nil
        hangTimer?.invalidate()
        hangTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.hangTick() }
        }
        HangPanel.shared.show(model: self)
    }

    private func hangTick() {
        guard hangAskOpen, let left = hangCountdown else { return }
        if left <= 1 {
            forceQuitGame()   // 답이 없고 여전히 굳어 있어요
        } else {
            hangCountdown = left - 1
        }
    }

    /// 굳음 확인 창을 닫아요. waited: "기다리기"를 눌렀으면 같은 굳음에는 다시 묻지 않아요.
    func stopHangAsk(waited: Bool = false) {
        hangTimer?.invalidate(); hangTimer = nil
        hangAskOpen = false
        hangCountdown = nil
        if waited { hangWaited = true }
        syncHangPanel()
    }

    func syncHangPanel() {
        if hangAskOpen || hangReport != nil || (forceQuitting && HangPanel.shared.isVisible) {
            HangPanel.shared.show(model: self)
        } else {
            HangPanel.shared.close()
        }
    }

    /// 진단 파일 내용을 그대로 보여 줘요 (보내기 전에 확인하라고)
    func viewHangReport() {
        if let f = hangReport { NSWorkspace.shared.open(f) }
    }

    func dismissHangReport() {
        finishReport()
    }

    /// 허용했을 때만: GitHub 이슈 작성 화면을 채워서 열고, 끌어다 놓을 진단 파일을 Finder에 보여 줘요.
    /// 런처가 직접 올리지는 않아요. 등록 버튼은 사용자가 눌러요.
    func sendHangReport() {
        guard let f = hangReport else { return }
        if let url = Self.hangIssueURL(file: f, appVersion: appVersion, crash: reportIsCrash ? crashExe : nil) {
            NSWorkspace.shared.open(url)
        }
        NSWorkspace.shared.activateFileViewerSelecting([f])
        forceQuitNote = "이슈 창에 \(f.lastPathComponent) 파일을 끌어다 놓고 등록해 주세요."
        finishReport()
    }

    /// 진단을 보냈거나 보내지 않기로 했어요. 충돌 진단이면 감시가 남긴 표시도 지워요 (다시 묻지 않게).
    private func finishReport() {
        if reportIsCrash { Task { _ = await ctlRun("crash-seen") } }
        hangReport = nil
        reportIsCrash = false
        syncHangPanel()
    }

    static let hangAutoQuitSeconds = 60

    /// 충돌한 프로그램에 맞는 제목
    static func crashTitle(_ exe: String) -> String {
        let e = exe.lowercased()
        if e.hasPrefix("azurpromilia") { return "게임이 충돌해서 꺼졌어요" }
        if e.hasPrefix("ngm") || e.hasPrefix("sig") { return "게임을 켜는 NGM이 충돌했어요" }
        if e.hasPrefix("nexonplug") { return "넥슨 플러그가 충돌했어요" }
        return exe.isEmpty || exe == "none" ? "넥슨 프로그램이 충돌했어요" : "넥슨 프로그램이 충돌했어요 (\(exe))"
    }

    /// live의 trouble 묶음. 없거나 사용자가 닫은 판(trouble_at)이면 nil
    static func parseTrouble(_ kv: [String: String]) -> Trouble? {
        guard let k = kv["trouble"], k != "none", let at = Int(kv["trouble_at"] ?? ""), at > 0,
              at != UserDefaults.standard.integer(forKey: "troubleDismissedAt") else { return nil }
        func list(_ s: String?) -> [String] {
            guard let s, s != "none" else { return [] }
            return s.split(separator: ",").map(String.init)
        }
        return Trouble(kind: k, what: list(kv["trouble_what"]), risky: list(kv["risky"]), at: at)
    }

    func dismissTrouble() {
        if let t = trouble { UserDefaults.standard.set(t.at, forKey: "troubleDismissedAt") }
        trouble = nil
    }

    /// 안전하게 켜기: 실험 설정을 이번 한 번만 빼고 엔진도 그 판만 기본 엔진으로, 넥슨 플러그부터 새로 켜요 (azurctl.sh play --safe)
    func playSafe() {
        guard !acting else { return }
        if let why = startBlockedReason { notice = why; return }
        dismissTrouble()
        acting = true
        Task {
            let (status, out) = await ctlRun("play", "--safe", timeout: 150)
            errorText = status == 0 ? nil : out.trimmingCharacters(in: .whitespacesAndNewlines)
            notePlugFix(out)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            acting = false
            await refreshRunning()
        }
    }

    static func hangIssueURL(file: URL, appVersion: String, crash: String? = nil) -> URL? {
        // 진단 파일의 머리말 세 줄(시각, 런처·런타임 버전, 설정)만 본문에 넣어요. 나머지는 파일로 붙여요.
        // 충돌이면 충돌한 프로그램, 예외, 맨 위 세 단계의 위치도 넣어요 (같은 충돌끼리 찾기 쉽게).
        let lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "")
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        var headLines = Array(lines.prefix(3))
        if crash != nil {
            headLines += lines.filter { $0.hasPrefix("충돌한 프로그램:") || $0.hasPrefix("Unhandled exception:") }.prefix(2)
            headLines += lines.filter { $0.range(of: #"^(=>| +)[0-2] 0x"#, options: .regularExpression) != nil }.prefix(3)
        }
        let head = headLines.joined(separator: "\n")
        let what = crash.map { crashTitle($0) }
        var model = [CChar](repeating: 0, count: 64)
        var size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let body = """
        \(what.map { "\($0). 런처가 남긴 충돌 진단이에요." } ?? "게임이 굳어서 런처가 남긴 진단이에요.")

        - 런처: \(appVersion)
        - macOS: \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)
        - 맥: \(String(cString: model)), 메모리 \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)GB

        ```
        \(head)
        ```

        **진단 파일**: `\(file.lastPathComponent)` ← Finder에 보이는 이 파일을 여기에 끌어다 놓아 주세요.

        \(what == nil ? "**굳기 전에 하던 일** (알면 적어 주세요):" : "**충돌하기 전에 하던 일** (알면 적어 주세요. 넥슨 업데이트 직후였는지도요):")

        """
        var c = URLComponents(string: "https://github.com/SELCORE/azur-promilia-launcher/issues/new")
        c?.queryItems = [
            URLQueryItem(name: "title", value: what.map { "[충돌] \($0) (런처 \(appVersion))" } ?? "[굳음] 게임이 멈췄어요 (런처 \(appVersion))"),
            URLQueryItem(name: "labels", value: "bug"),
            URLQueryItem(name: "body", value: body),
        ]
        // URLComponents는 +를 그대로 두는데, GitHub은 주소의 +를 빈칸으로 읽어요 (충돌 위치 "(+0x1b2c3)"가 깨져요)
        let query = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = query
        return c?.url
    }

    /// 새 릴리스 여러 개(최근 것부터)의 노트를 업데이트 화면에 보일 글로 묶어요.
    ///  - text: 하나면 그 릴리스의 "바뀐 점", 여럿이면 "## v버전" 제목 아래 각각의 "바뀐 점" ("다시 받는 것"은 빼요)
    ///  - downloads: 각 릴리스의 "### 다시 받는 것" 가운데 실제로 받는 줄 ("없어요", "…과/와 같아요" 줄은 빼요).
    ///    여럿이면 줄 앞에 버전을 붙여요.
    ///  - known: 모든 릴리스가 "다시 받는 것"을 적어 두었는지 (옛 릴리스에는 없어서, 없으면 받을 게 없다고 하지 않아요)
    static func releaseNotes(_ newer: [(version: String, body: String)]) -> (text: String, downloads: [String], known: Bool) {
        var parts: [String] = [], downloads: [String] = [], known = !newer.isEmpty
        for (v, body) in newer {
            let changes = changesSection(body)
            var kept: [String] = [], inDownloads = false, sawDownloads = false
            for l in changes.components(separatedBy: "\n") {
                if l.hasPrefix("### ") { inDownloads = l.contains("다시 받는 것"); sawDownloads = sawDownloads || inDownloads
                    if inDownloads { continue } }
                if inDownloads {
                    let t = l.trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix("- ") else { continue }
                    let item = String(t.dropFirst(2))
                    if item.hasPrefix("없어요") || item.range(of: #"[과와] 같아요\.?$"#, options: .regularExpression) != nil { continue }
                    downloads.append(newer.count > 1 ? "v\(v): \(item)" : item)
                } else { kept.append(l) }
            }
            if !sawDownloads { known = false }
            let text = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            parts.append(newer.count > 1 ? "## v\(v)\n" + text : text)
        }
        return (parts.joined(separator: "\n\n"), downloads, known)
    }

    /// 릴리스 노트에서 "## 바뀐 점" 부분만 (다음 "## " 제목 전까지). 없으면 앞부분.
    static func changesSection(_ body: String) -> String {
        let lines = body.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        var out: [String] = [], inside = false
        for l in lines {
            if l.hasPrefix("## ") { if inside { break }; inside = l.contains("바뀐 점"); continue }
            if inside { out.append(l) }
        }
        if out.isEmpty { out = Array(lines.prefix(20)) }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 업데이트 버튼(소식 띠, 설정): 바로 받지 않고 업데이트 화면을 열어요.
    func selfUpdate() {
        guard newVersion != nil else { return }
        showUpdate = true
    }

    /// 업데이트 화면의 업데이트: 새 런처를 받아 검사하고(azurctl.sh self-update), 이 앱이 꺼지면 바꿔서 다시 열어요.
    /// 바꾸는 일은 launchd 작업이 해요. 이 앱이 꺼질 때 같이 꺼지지 않아요.
    func startSelfUpdate() {
        guard let v = newVersion, !updating else { return }
        if gameRunning {
            notice = "게임을 끈 뒤에 업데이트해 주세요. 게임 중에는 런처를 바꾸지 않아요."
            return
        }
        updating = true
        updateError = nil
        resetProgress()
        setupStarted = Date()
        setupHeading = "업데이트"
        setupTitle = "새 런처 찾기"
        Task {
            let pid = String(ProcessInfo.processInfo.processIdentifier)
            let (rc, out) = await shell([ctl, "self-update", "--app", Bundle.main.bundlePath, "--version", v,
                                         "--wait-pid", pid], timeout: 600, onLine: { line in
                Task { @MainActor [weak self] in self?.handleProgressLine(line) }
            })
            if rc == 0, out.contains("self-update: ready") {
                NSApp.terminate(nil)
                return
            }
            updating = false
            resetProgress()
            let why = out.split(whereSeparator: \.isNewline).last { $0.hasPrefix("오류: ") }
            updateError = why.map { String($0.dropFirst(4)) } ?? "알 수 없는 문제가 생겼어요. 문제 보고를 눌러 주세요."
        }
    }

    /// 업데이트할 때 남겨 둔 이전 런처 (azurctl.sh self-update가 ~/Library/Caches/…/previous에 zip으로 남겨요)
    var previousDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/local.azur-promilia-launcher/previous")
    }

    func loadPreviousVersion() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: previousDir.appendingPathComponent("launcher.zip").path),
              let v = try? String(contentsOf: previousDir.appendingPathComponent("version"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              v.range(of: #"^[0-9]+(\.[0-9]+){1,3}$"#, options: .regularExpression) != nil, v != appVersion
        else { previousVersion = nil; return }
        previousVersion = v
    }

    /// 설정의 "이전 버전으로 되돌리기": 남겨 둔 런처로 바꾸고(azurctl.sh self-rollback), 이 앱이 꺼지면 다시 열어요.
    func rollbackLauncher() {
        guard let v = previousVersion, !updating else { return }
        if gameRunning {
            notice = "게임을 끈 뒤에 되돌려 주세요. 게임 중에는 런처를 바꾸지 않아요."
            return
        }
        updating = true
        Task {
            let pid = String(ProcessInfo.processInfo.processIdentifier)
            let (rc, out) = await shell([ctl, "self-rollback", "--app", Bundle.main.bundlePath, "--wait-pid", pid], timeout: 120)
            if rc == 0, out.contains("self-update: ready") {
                NSApp.terminate(nil)
                return
            }
            updating = false
            let why = out.split(whereSeparator: \.isNewline).last { $0.hasPrefix("오류: ") }
            notice = "v\(v)으로 되돌리지 못했어요: " + (why.map { String($0.dropFirst(4)) } ?? "알 수 없는 문제가 생겼어요.")
            loadPreviousVersion()
        }
    }

    /// 업데이트한 뒤 처음 켜졌으면 결과(.update/result)를 읽어 알려 줘요. 이때는 "열면 바로 게임 시작"을 건너뛰어요.
    private func consumeUpdateResult() {
        // 0.5.3.1부터는 내장 디스크 캐시에, 그 전 런처는 런처 데이터의 .update에 결과를 남겨요.
        let fresh = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/local.azur-promilia-launcher/update")
        let dirs = [fresh, appHome.appendingPathComponent(".update")]
        guard let dir = dirs.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("result").path) }),
              let text = try? String(contentsOf: dir.appendingPathComponent("result"), encoding: .utf8) else { return }
        autoPlayed = true
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("ok ") {
            try? FileManager.default.removeItem(at: dir)
            updateDone = "런처를 v\(appVersion)로 업데이트했어요. 문제가 있으면 설정 → 빠른 작업에서 이전 버전으로 되돌릴 수 있어요."
        } else {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("result"))
            updateDone = "런처를 업데이트하지 못했어요: " + String(line.dropFirst(5))
        }
    }

    func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }, pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// 문제 보고 미리 보기의 한 부분 ("#### " 제목 하나와 그 아래 줄들). 맨 앞 요약은 title이 빈칸이고 늘 넣어요.
    struct ReportSection: Identifiable {
        let id: Int
        let title: String
        let body: String
        var include = true
    }
    /// 문제 보고 미리 보기 화면 (보낼 내용을 보여 주고, 부분을 빼거나 글을 고친 뒤 복사해요)
    @Published var reportSections: [ReportSection] = []
    @Published var reportText = ""
    @Published var showReport = false
    @Published var reportPreparing = false

    /// "#### " 제목으로 나눠요. 제목 앞부분(요약)은 title이 빈칸이에요.
    static func reportSplit(_ text: String) -> [ReportSection] {
        var out: [ReportSection] = [], title = "", lines: [String] = []
        func push() {
            let body = lines.joined(separator: "\n")
            if !title.isEmpty || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(ReportSection(id: out.count, title: title, body: body))
            }
        }
        for l in text.components(separatedBy: "\n") {
            if l.hasPrefix("#### ") { push(); title = String(l.dropFirst(5)); lines = [l] }
            // 맨 끝의 사양 요약은 제목 없는 부분으로 따로 둬서, 앞 부분을 빼도 늘 들어가요
            else if l.hasPrefix("사양 요약:") { push(); title = ""; lines = [l] }
            else { lines.append(l) }
        }
        push()
        return out
    }

    static func reportJoin(_ sections: [ReportSection]) -> String {
        sections.filter { $0.include || $0.title.isEmpty }.map(\.body).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// 문제 보고: 상태와 로그(개인정보 가림)를 모아 미리 보기 화면을 열어요. 복사는 사용자가 확인한 뒤에 해요.
    func report() {
        guard !reportPreparing else { return }
        reportPreparing = true
        Task {
            let (_, out) = await shell(["-c", "AZUR_APP_VERSION=\"$1\" \"$0\" report", ctl, appVersion], timeout: 90)
            reportPreparing = false
            reportSections = Self.reportSplit(out)
            reportText = Self.reportJoin(reportSections)
            showReport = true
        }
    }

    /// 미리 보기에서 부분을 넣거나 빼면 글을 다시 만들어요 (직접 고친 내용은 이때 사라져요).
    func toggleReportSection(_ id: Int) {
        guard let i = reportSections.firstIndex(where: { $0.id == id }) else { return }
        reportSections[i].include.toggle()
        reportText = Self.reportJoin(reportSections)
    }

    /// 이슈 양식을 열면서 "맥과 macOS", "런처 버전과 엔진" 칸을 미리 채워요 (보고를 잘라 붙여도 사양이 남게, 이슈 #12).
    static func reportIssueURL(repo: String, appVersion: String, engine: String) -> URL? {
        func sys(_ name: String) -> String {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
            var buf = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "" }
            return String(cString: buf)
        }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let mac = "\(sys("hw.model")) / \(sys("machdep.cpu.brand_string")) / 메모리 \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)GB / macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        var c = URLComponents(string: "https://github.com/\(repo)/issues/new")
        c?.queryItems = [
            URLQueryItem(name: "template", value: "bug_report.yml"),
            URLQueryItem(name: "mac", value: mac),
            URLQueryItem(name: "version", value: "런처 \(appVersion) / 엔진 \(engine)"),
        ]
        let query = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")   // GitHub은 +를 빈칸으로 읽어요
        c?.percentEncodedQuery = query
        return c?.url
    }

    /// 미리 보기의 "복사하고 양식 열기": 보이는 글 그대로 복사하고 logs/report.md에도 남겨요.
    func sendReport() {
        let out = reportText
        let file = appHome.appendingPathComponent("logs/report.md")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? out.write(to: file, atomically: true, encoding: .utf8)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(out, forType: .string)
        if let url = Self.reportIssueURL(repo: repo, appVersion: appVersion, engine: engineInstalled) {
            NSWorkspace.shared.open(url)
        }
        showReport = false
        notice = "문제 보고 내용을 클립보드에 복사했어요. 열린 GitHub 이슈 양식의 \"런처 보고 내용\" 칸에 붙여 넣어 주세요. 같은 내용이 logs/report.md에도 저장돼요."
    }

    /// 저장 공간 정리: 지워도 되는 것 (azurctl.sh cleanup의 "item <이름> <바이트> <설명>" 줄)
    struct CleanupItem: Identifiable { let id: String; let bytes: Int64; let label: String }
    @Published var cleanupItems: [CleanupItem] = []
    @Published var showCleanup = false

    static func byteText(_ b: Int64) -> String {
        b >= 1_073_741_824 ? String(format: "%.1fGB", Double(b) / 1_073_741_824)
            : b >= 1_048_576 ? String(format: "%.0fMB", Double(b) / 1_048_576) : "1MB 미만"
    }

    func scanCleanup() {
        guard !busy else { return }
        busy = true
        Task {
            let (_, out) = await ctlRun("cleanup", timeout: 120)
            busy = false
            cleanupItems = out.split(whereSeparator: \.isNewline).compactMap { l in
                let f = l.split(separator: " ", maxSplits: 3).map(String.init)
                guard f.count == 4, f[0] == "item", let b = Int64(f[2]) else { return nil }
                return CleanupItem(id: f[1], bytes: b, label: f[3])
            }
            if cleanupItems.isEmpty { notice = "정리할 것이 없어요." } else { showCleanup = true }
        }
    }

    func applyCleanup() {
        guard !busy else { return }
        if gameRunning { notice = "게임을 끈 뒤에 정리해 주세요."; return }
        busy = true
        Task {
            let (_, out) = await shell([ctl, "cleanup", "--apply"] + cleanupItems.map(\.id), timeout: 600)
            busy = false
            cleanupItems = []
            notice = out.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// 지우기: keepGame이면 받은 게임은 남겨요.
    func uninstall(keepGame: Bool) {
        busy = true
        Task {
            let (status, out) = await ctlRun("uninstall", keepGame ? "--keep-game" : "--all", timeout: nil)
            busy = false
            notice = status == 0
                ? out.trimmingCharacters(in: .whitespacesAndNewlines) + "\n앱 자체는 응용 프로그램 폴더에서 휴지통으로 옮기면 지워져요."
                : out.trimmingCharacters(in: .whitespacesAndNewlines)
            await refresh()
        }
    }

    func loadSettings() async {
        loading = true
        defer { loading = false }
        let (_, out) = await ctlRun("settings")
        var kv: [String: String] = [:]
        for line in out.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { kv[parts[0]] = parts[1] }
        }
        metalHud = kv["metal_hud"] == "1"
        frameLog = kv["frame_log"] == "1"
        retina = kv["retina"] == "1"
        upscale = ["1.5", "2"].contains(kv["upscale"] ?? "") ? kv["upscale"]! : "0"
        hdr = kv["hdr"] == "1"
        hdrPeak = kv["hdr_peak"] ?? "4"
        leftCmdCtrl = kv["left_cmd_ctrl"] == "1"
        gameHangul = kv["game_hangul"] != "0"
        gameMode = kv["game_mode"] != "0"
        gameModeForce = kv["game_mode_force"] == "1"
        gameModeTool = kv["game_mode_tool"] == "1"
        minimizePlug = kv["minimize_plug"] != "0"
        avx2 = kv["avx2"] != "0"
        semReuse = kv["sem_reuse"] != "0"
        vprotFast = kv["vprot_fast"] == "1"
        cpuLimit = Int(kv["cpu_limit"] ?? "0") ?? 0
        engine = kv["engine"] ?? "default"
        // 깔린 엔진, 고를 수 있는 엔진, 권하는 엔진: "want=… installed=… engines=lite,test recommend=… lite_rev=…"
        let (_, engineOut) = await ctlRun("engine")
        var ekv: [String: String] = [:]
        for word in engineOut.split(whereSeparator: { $0 == " " || $0.isNewline }) {
            let parts = word.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { ekv[parts[0]] = parts[1] }
        }
        engineInstalled = ekv["installed"] ?? "default"
        engineChoices = (ekv["engines"] ?? "").split(separator: ",").map(String.init)
        engineRecommend = ekv["recommend"] ?? "default"
        engineRevs = [:]
        for e in engineChoices { engineRevs[e] = ekv["\(e)_rev"] }
        afterGame = kv["after_game"] ?? "restore"
        batteryFps = kv["battery_fps"] != "0"
        menuBar = kv["menu_bar"] != "0"
        screenshotKey = kv["screenshot_key"] != "0"
        quitKey = kv["quit_key"] != "0"
        autoQuit = kv["auto_quit"] != "0"
        autoPlay = kv["auto_play"] == "1"
        customFps = kv["custom_fps"] == "1"
        fps = kv["fps"] ?? "60"
        httpProxy = kv["http_proxy"] == "1"
        httpProxyHost = kv["http_proxy_host"] ?? ""
    }

    func save(_ key: String, _ value: String) {
        guard !loading else { return }
        // 숫자는 저장하기 전에 여기서 먼저 확인해요 (잘못된 값으로 스크립트를 부르지 않게).
        let limits: [String: (ClosedRange<Int>, String)] = [
            "fps": (30...360, "주사율은 30에서 360 사이 숫자로 넣어 주세요."),
        ]
        if let (range, message) = limits[key] {
            guard let n = Int(value), range.contains(n) else {
                errorText = message
                Task { await loadSettings() }
                return
            }
        }
        Task {
            let (status, out) = await ctlRun("set", key, value)
            if status != 0 {
                errorText = out.trimmingCharacters(in: .whitespacesAndNewlines)
                await loadSettings()
            } else {
                errorText = nil
            }
        }
    }

    func save(_ key: String, _ on: Bool) { save(key, on ? "1" : "0") }

    /// 엔진 고르기. 받을 파일이 있으면 엔진 받기 화면을 띄우고(다운로드를 눌러야 받아요), 없으면 바로 바꿔요.
    func pickEngine(_ to: String) {
        guard !busy, !loading, !engineChanging, engineTarget == nil, to != engine else { return }
        if running || acting {
            notice = "게임과 넥슨 플러그를 모두 끈 뒤에 엔진을 바꿀 수 있어요."
            return
        }
        // 받을 파일을 확인할 때부터 엔진 바꾸기예요. 그동안 게임시작과 다른 작업을 막아요
        // (확인이 끝나고 바로 바꿀 때, 그 사이에 누른 게임시작의 엔진 맞추기와 겹치지 않게).
        busy = true
        engineChanging = true
        Task {
            let (status, out) = await ctlRun("engine-plan", to, timeout: 120)
            // 아래는 기다림 없이 이어져서, 풀었다가 changeEngine이 다시 잡는 사이에 다른 일이 끼지 않아요.
            busy = false
            engineChanging = false
            guard status == 0 else { errorText = out.trimmingCharacters(in: .whitespacesAndNewlines); return }
            var kv: [String: Double] = [:]
            for word in out.split(whereSeparator: { $0 == " " || $0.isNewline }) {
                let parts = word.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2, let n = Double(parts[1]) { kv[parts[0]] = n }
            }
            if (kv["download"] ?? 0) > 0 {
                enginePackageBytes = kv["package"] ?? 0
                engineRuntimeBytes = kv["runtime"] ?? 0
                engineError = nil
                engineTarget = to
            } else {
                changeEngine(to)
            }
        }
    }

    /// 직접 받은 GPTK(디스크 이미지)에서 D3DMetal 엔진 꾸러미를 만들어요. 파일은 이 맥의 런처 데이터 폴더에만 둬요.
    func importGPTK(_ url: URL) {
        guard !busy else { return }
        busy = true
        progress = "D3DMetal 엔진을 만드는 중…"
        Task {
            let (status, out) = await ctlRun("gptk-import", url.path, timeout: 600)
            let lines = out.split(whereSeparator: \.isNewline).map(String.init)
            if status != 0 {
                errorText = lines.last(where: { $0.hasPrefix("오류:") || $0.hasPrefix("주의:") }) ?? "GPTK를 가져오지 못했어요."
            } else {
                errorText = nil
                notice = lines.first(where: { $0.hasPrefix("D3DMetal") }) ?? "D3DMetal 엔진을 만들었어요."
            }
            busy = false
            progress = ""
            await loadSettings()
        }
    }

    /// 받을 파일 없이 엔진 바꾸기: 전에 쓰던 엔진의 파일을 지우고 새 엔진을 깔아요. 못 바꾸면 스크립트가 원래 엔진으로 되돌려요.
    func changeEngine(_ to: String) {
        guard !busy, !acting else { return }
        busy = true
        engineChanging = true
        engine = to
        progress = "\(Self.engineTitle(to)) 엔진으로 바꾸는 중…"
        Task {
            let (status, out) = await ctlRun("engine", to, timeout: 900)
            let text = Self.engineResult(out)
            if status != 0 { errorText = text } else { errorText = nil; notice = text }
            busy = false
            engineChanging = false
            progress = ""
            await loadSettings()
        }
    }

    /// 굳거나 충돌해서 꺼 둔 시험 엔진의 실험을 다시 켜요 (azurctl.sh engine test가 TEST_AUTO_OFF를 지워요).
    func testExperimentOn() {
        guard !busy, !running, !acting else { return }
        busy = true
        engineChanging = true
        Task {
            let (status, out) = await ctlRun("engine", "test", timeout: 120)
            if status != 0 { errorText = Self.engineResult(out) } else {
                errorText = nil
                testAutoOff = false
                notice = "시험 엔진의 실험을 다시 켰어요. 다음에 게임을 켤 때부터 적용돼요."
            }
            busy = false
            engineChanging = false
        }
    }

    /// 엔진 받기 화면의 다운로드: 받는 동안 그 화면에 진행을 보여 주고, 다 깔리면 화면을 닫아요.
    func startEngineDownload() {
        guard let to = engineTarget, !engineChanging, !busy else { return }
        if running || acting {
            engineError = "게임과 넥슨 플러그를 모두 끈 뒤에 다시 눌러 주세요."
            return
        }
        engineChanging = true
        engineError = nil
        busy = true
        resetProgress()
        setupStarted = Date()
        setupHeading = "엔진 바꾸기"
        setupTitle = "\(Self.engineTitle(to)) 엔진 받기"
        Task {
            let (status, out) = await shell([ctl, "engine", to], timeout: 3600, onLine: { line in
                Task { @MainActor [weak self] in self?.handleProgressLine(line) }
            })
            resetProgress()
            engineChanging = false
            busy = false
            progress = ""
            await loadSettings()
            let text = Self.engineResult(out)
            if status == 0 {
                engineTarget = nil
                notice = text
            } else {
                let why = out.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix("주의: ") || $0.hasPrefix("오류: ") }
                engineError = why.isEmpty ? text : why.map { String($0.dropFirst(4)) }.joined(separator: " ")
            }
        }
    }

    /// azurctl.sh engine 의 출력에서 진행 줄을 빼고 결과만 남겨요.
    static func engineResult(_ out: String) -> String {
        out.split(whereSeparator: \.isNewline).map(String.init)
            .filter { !$0.hasPrefix("@progress") && !$0.hasPrefix("받는 중:") && !$0.hasPrefix("==> ") && !$0.hasPrefix("@note") }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func resetProgress() {
        setupStep = 0; setupTitle = ""; setupNote = nil; setupStarted = nil; setupHeading = nil
        dlName = ""; dlDone = 0; dlTotal = 0; dlRate = 0; dlLast = nil
    }

    /// azurctl.sh가 내보내는 진행 한 줄을 화면 상태로 바꿔요.
    func handleProgressLine(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("@progress ") {
            let parts = line.split(separator: " ", maxSplits: 3).map(String.init)
            guard parts.count >= 3, let done = Double(parts[1]), let total = Double(parts[2]) else { return }
            let name = parts.count > 3 ? parts[3] : dlName
            let now = Date()
            if name != dlName { dlName = name; dlRate = 0; dlLast = nil }
            if let (t, d) = dlLast, now.timeIntervalSince(t) >= 0.4, done >= d {
                let r = (done - d) / now.timeIntervalSince(t)
                dlRate = dlRate == 0 ? r : dlRate * 0.7 + r * 0.3
            }
            if dlLast == nil || now.timeIntervalSince(dlLast!.0) >= 0.4 { dlLast = (now, done) }
            dlDone = done; dlTotal = total
            setupNote = nil
        } else if line.hasPrefix("@note ") {
            setupNote = String(line.dropFirst(6)); dlName = ""
        } else if line.hasPrefix("받는 중: ") {
            dlName = String(line.dropFirst(6)); dlDone = 0; dlTotal = 0; dlRate = 0; dlLast = nil
        } else if line.hasPrefix("==> ") {
            let text = String(line.dropFirst(4))
            // "3/6 WebView2 …" 이면 단계, 아니면 지금 하는 일
            if let slash = text.firstIndex(of: "/"), let n = Int(text[..<slash]),
               let space = text.firstIndex(of: " "), let total = Int(text[text.index(after: slash)..<space]) {
                setupStep = n; setupSteps = total; setupTitle = String(text[text.index(after: space)...])
                dlName = ""; setupNote = nil
            } else {
                setupTitle = text
            }
            progress = text
        }
    }

    func setup() {
        busy = true
        errorText = nil
        progress = "준비를 시작해요…"
        resetProgress()
        setupStarted = Date()
        setupTitle = "준비를 시작해요…"
        Task {
            let (status, out) = await shell(
                // CrossOver 보틀에 있는 WebView2와 게임은 azurctl이 직접 찾아 써요. 경로를 셸 글로 다시 읽지 않아요(eval 없음).
                [ctl, "setup", "--auto-sources"],
                timeout: nil,
                onLine: { line in
                    Task { @MainActor [weak self] in self?.handleProgressLine(line) }
                })
            busy = false
            resetProgress()
            if status != 0 {
                let lastLines = out.split(whereSeparator: \.isNewline).suffix(3).joined(separator: "\n")
                errorText = "준비하다가 문제가 생겼어요.\n\(lastLines)"
            }
            try? out.write(to: appHome.appendingPathComponent("logs/setup.log"), atomically: true, encoding: .utf8)
            await refresh()
            if status == 0 && state == .ready {
                welcomeNote = "준비가 끝났어요. 게임시작을 누르면 넥슨 플러그가 열려요. 로그인하고, 처음이면 넥슨 플러그에서 게임(약 82GB)을 설치해 주세요."
            }
        }
    }

    func launchPlug() {
        guard !acting else { return }
        if let why = startBlockedReason { notice = why; return }
        acting = true
        Task {
            let (status, out) = await ctlRun("plug", timeout: 120)
            errorText = status == 0 ? nil : out.trimmingCharacters(in: .whitespacesAndNewlines)
            notePlugFix(out)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            acting = false
            await refreshRunning()
        }
    }

    /// "넥슨 플러그 보기"와 "넥슨 플러그에서 로그인": 최소화된 넥슨 플러그를 다시 띄우고 앞으로 꺼내요. 꺼져 있으면 켜요.
    /// 게임시작을 기다리는 중이면 감시가 이번에는 더 숨기지 않아요 (show-plug). 앱을 앞으로 꺼내기만 하면
    /// 감시가 3초 안에 다시 내려서 로그인할 수 없었어요.
    func showPlug() {
        guard !acting else { return }
        if !plugRunning {
            if let why = startBlockedReason { notice = why; return }
            launchPlug(); Task { await bringPlugForward() }; return
        }
        acting = true
        Task {
            _ = await ctlRun("show-plug", timeout: 30)
            await bringPlugForward()
            acting = false
            await refreshRunning()
        }
    }

    func notePlugFix(_ out: String) {
        if let line = out.split(whereSeparator: \.isNewline).first(where: { $0.contains("되살렸어요") }) {
            plugFixNote = String(line)
        }
    }

    /// 넥슨 플러그를 켜고 로그인되면 바로 게임을 실행해요 (azurctl.sh play).
    func play() {
        guard !acting else { return }
        if let why = startBlockedReason { notice = why; return }
        acting = true
        Task {
            let (status, out) = await ctlRun("play", timeout: 120)
            errorText = status == 0 ? nil : out.trimmingCharacters(in: .whitespacesAndNewlines)
            notePlugFix(out)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            acting = false
            await refreshRunning()
        }
    }

    var thermalLabel: String {
        switch thermal {
        case .nominal: return "정상"
        case .fair: return "조금 높음"
        case .serious: return "높음"
        case .critical: return "매우 높음"
        @unknown default: return "모름"
        }
    }
    /// 발열이 높아서 맥이 성능을 낮추는 중이에요 (게임이 끊길 수 있어요)
    var throttling: Bool { thermal == .serious || thermal == .critical }

    func refreshPlayTime() async {
        let (rc, r) = await ctlPoll("playtime")
        guard rc == 0 else { return }
        var kv: [String: Int] = [:]
        for part in r.split(whereSeparator: { $0 == " " || $0.isNewline }) {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            if pair.count == 2 { kv[pair[0]] = Int(pair[1]) }
        }
        playTotal = kv["total"] ?? 0; playToday = kv["today"] ?? 0; playWeek = kv["week"] ?? 0
    }
    static func duration(_ sec: Int) -> String {
        let h = sec / 3600, m = (sec % 3600) / 60
        return h > 0 ? "\(h)시간 \(m)분" : "\(m)분"
    }
    /// "오늘 1시간 20분 · 최근 7일 5시간 3분 · 전체 34시간 10분". 기록이 없으면 nil.
    var playTimeLine: String? {
        guard playTotal >= 60 else { return nil }
        var parts: [String] = []
        if playToday >= 60 { parts.append("오늘 \(Self.duration(playToday))") }
        if playWeek >= 60 && playWeek != playToday && playWeek != playTotal { parts.append("최근 7일 \(Self.duration(playWeek))") }
        parts.append("전체 \(Self.duration(playTotal))")
        return parts.joined(separator: " · ")
    }

    var statusLine: String {
        var s: String
        if gameRunning {
            s = "게임 실행 중 · CPU \(gameCPU)%"
            if gameMem > 0 { s += String(format: " · 메모리 %.1fGB", Double(gameMem) / 1024) }
            s += " · 발열 \(thermalLabel)"
        }
        else if stage == "ngm" { s = "게임 켜는 중 · \(playAge)초" }
        else if stage == "login" { s = "넥슨 플러그 로그인 중 · \(playAge)초" }
        else if stage == "needlogin" { s = "로그인이 필요해요" }
        else if plugRunning { s = "넥슨 플러그 켜짐" }
        else if stale { s = "Wine 프로세스가 남아 있어요" }
        else { s = "꺼져 있음" }
        if onBattery { s += " · 배터리" }
        return s
    }

    /// 런타임 파일을 검사하고, 다르거나 검사 기준이 없으면 고쳐요.
    func checkRuntime() {
        guard !busy else { return }
        busy = true
        progress = "런타임 파일을 검사하는 중…"
        Task {
            let (_, out) = await ctlRun("verify-runtime", timeout: 300)
            let lines = out.split(whereSeparator: \.isNewline).map(String.init)
            if lines.last == "result=ok" {
                notice = "런타임 파일이 모두 받았을 때 그대로예요."
            } else if running {
                notice = lines.dropLast().joined(separator: "\n") + "\n넥슨 플러그와 게임을 종료한 뒤 다시 눌러 주세요. 그때 고쳐요."
            } else {
                progress = "런타임 파일을 고치는 중… (받아 둔 파일이 없으면 약 296MB를 받아요)"
                resetProgress()
                setupStarted = Date()
                setupTitle = "런타임 파일 고치기"
                let (status, fixOut) = await shell([ctl, "repair-runtime"], timeout: nil, onLine: { line in
                    Task { @MainActor [weak self] in self?.handleProgressLine(line) }
                })
                resetProgress()
                notice = fixOut.trimmingCharacters(in: .whitespacesAndNewlines)
                if status != 0 { errorText = notice; notice = nil }
            }
            busy = false
            progress = ""
        }
    }

    /// 이 맥 화면의 배율 (Retina는 2: 포인트 하나가 가로세로 2픽셀)
    var screenScale: CGFloat { (NSScreen.screens.first ?? NSScreen.main)?.backingScaleFactor ?? 2 }
    /// 업스케일이 실제로 쓰이는지: 켜 뒀고 주 화면이 Retina(2배)일 때만이에요. 1배 화면에서는 azurctl.sh가 넘기지 않아요.
    var upscaleActive: Bool { upscale != "0" && screenScale >= 2 }

    /// 게임 화면을 ~/Pictures/Azur Promilia에 PNG로 저장해요 (macOS screencapture로 게임 창만 찍어요).
    func takeScreenshot(fromHotKey: Bool = false) {
        if fromHotKey && !screenshotKey { return }
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            notice = "스크린샷을 찍으려면 화면 기록 권한이 필요해요.\n시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹화에서 '아주르 프로밀리아 런처'를 켠 뒤 런처를 다시 열어 주세요."
            return
        }
        let gamePIDs = Set(NSWorkspace.shared.runningApplications.filter {
            $0.localizedName == "AzurPromilia.exe" || ($0.bundleIdentifier ?? "").hasSuffix(".AzurPromilia.exe")
        }.map(\.processIdentifier))
        let windows = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let game = windows.filter {
            let pid = $0[kCGWindowOwnerPID as String] as? pid_t ?? 0
            let owner = $0[kCGWindowOwnerName as String] as? String ?? ""
            return ($0[kCGWindowLayer as String] as? Int) == 0 && (gamePIDs.contains(pid) || owner.contains("AzurPromilia"))
        }.max { a, b in
            func area(_ w: [String: Any]) -> CGFloat {
                let r = CGRect(dictionaryRepresentation: (w[kCGWindowBounds as String] as! CFDictionary)) ?? .zero
                return r.width * r.height
            }
            return area(a) < area(b)
        }
        guard let id = game?[kCGWindowNumber as String] as? Int else {
            if !fromHotKey { notice = "게임 창을 찾지 못했어요. 게임이 켜져 있을 때 찍어 주세요." }
            return
        }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Azur Promilia")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let file = dir.appendingPathComponent("Azur Promilia \(f.string(from: Date())).png")
        Task {
            _ = await shell(["-c", "/usr/sbin/screencapture -x -o -l\"$0\" \"$1\"", String(id), file.path], timeout: 15)
            if FileManager.default.fileExists(atPath: file.path) {
                NSSound(named: "Tink")?.play()
            } else {
                errorText = "스크린샷을 저장하지 못했어요."
            }
        }
    }

    func openScreenshots() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Azur Promilia")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    /// 브라우저 로그인을 마치고 돌아온 ngm:// / nexonplug:// 링크를 넥슨 플러그에 넘겨요 (azurctl.sh open-url).
    /// 넥슨 플러그가 꺼져 있으면 켜면서 넘겨요.
    func openPlugURL(_ url: String) {
        if MacNexonLink.isOtherGame(url) { openInMacPlug(url); return }
        Task {
            // 엔진을 바꾸는 등 런처가 작업 중이면 넥슨 플러그를 켜지 않아요 (startBlockedReason).
            // 로그인 결과를 버리지 않게 끝날 때까지(30분까지) 기다렸다가 넘겨요.
            var waited = 0
            while !plugRunning, startBlockedReason != nil, waited < 1800 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited += 1
            }
            if !plugRunning, let why = startBlockedReason {
                errorText = "브라우저 로그인 결과를 넥슨 플러그에 넘기지 못했어요. \(why)"
                return
            }
            let (status, out) = await ctlRun("open-url", url, timeout: 120)
            if status != 0 {
                errorText = "브라우저 로그인 결과를 넥슨 플러그에 넘기지 못했어요.\n"
                    + out.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                await bringPlugForward()
            }
            await refreshRunning()
        }
    }

    /// 다른 넥슨 게임을 켜는 링크를 맥용 넥슨 플러그로 그대로 넘겨요. 링크에 로그인 토큰이 들어 있어서 화면이나 기록에 남기지 않아요.
    private func openInMacPlug(_ link: String) {
        autoPlayed = true   // 이 링크 때문에 런처가 켜졌어도 "바로 게임 시작"으로 아주르 프로밀리아를 켜지 않아요
        guard let url = URL(string: link), let app = MacNexonLink.macPlugApp(for: url) else {
            // errorText를 쓰면 준비 화면이 "준비하다가 멈췄어요"로 보여요
            notice = "다른 넥슨 게임을 켜는 링크예요. 이 런처는 아주르 프로밀리아만 켤 수 있어요.\n"
                + "맥용 넥슨 플러그를 설치하고 한 번 연 뒤 다시 눌러 주세요."
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard error != nil else { return }
            Task { @MainActor in
                self.notice = "맥용 넥슨 플러그를 열지 못해서 게임을 켜는 링크를 넘기지 못했어요."
            }
        }
    }

    /// Safari가 링크를 이 앱에 넘기면 macOS가 런처를 앞으로 꺼내요. 로그인 결과를 받는 건 넥슨 플러그라서
    /// 넥슨 플러그를 앞으로 보내요. 방금 켰으면 나타날 때까지 20초까지 기다려요.
    func bringPlugForward() async {
        for _ in 0..<40 {
            let plug = NSWorkspace.shared.runningApplications.first {
                $0.localizedName == "NexonPlug.exe" || ($0.bundleIdentifier ?? "").hasSuffix(".NexonPlug.exe")
            }
            if let plug {
                if #available(macOS 14.0, *) {
                    NSApp.yieldActivation(to: plug)
                    plug.activate()
                } else {
                    plug.activate(options: [.activateIgnoringOtherApps])
                }
                return
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    /// 넥슨 플러그와 게임을 끄고, 서버를 잃고 남은 Wine 프로세스도 정리해요.
    func stop() {
        guard !acting else { return }
        acting = true
        stale = false
        Task {
            _ = await ctlRun("stop", timeout: 60)
            acting = false
            staleCount = 0
            await refreshRunning()
        }
    }

    func openLogs() {
        let logs = appHome.appendingPathComponent("logs")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(logs)
    }

    // MARK: 설치 위치

    @Published var homeReal = ""
    @Published var homeLinked = false
    @Published var homeKB = 0
    /// 화면에 보일 짧은 경로 (~ 줄이기)
    var homeShort: String {
        let h = NSHomeDirectory()
        return homeReal.hasPrefix(h) ? "~" + homeReal.dropFirst(h.count) : homeReal
    }
    func loadHomeInfo() async {
        let (_, out) = await ctlRun("home-info", timeout: 120)
        guard let line = out.split(whereSeparator: \.isNewline).last.map(String.init) else { return }
        // real=<경로, 공백 있음> linked=0|1 missing=0|1 kb=N
        guard let r = line.range(of: "real="), let l = line.range(of: " linked=") else { return }
        homeReal = String(line[r.upperBound..<l.lowerBound])
        homeLinked = line.contains(" linked=1")
        if let k = line.range(of: " kb=") { homeKB = Int(line[k.upperBound...]) ?? 0 }
    }

    /// 런처 데이터를 다른 폴더로 (to == nil 이면 원래 자리, 내장 디스크로) 옮겨요.
    func moveHome(to dest: URL?) {
        guard !busy else { return }
        if running { notice = "넥슨 플러그나 게임이 켜져 있어요. 모두 종료한 뒤 옮겨 주세요."; return }
        busy = true
        errorText = nil
        resetProgress()
        setupStarted = Date()
        setupHeading = "설치 위치 옮기기"
        setupTitle = "옮길 준비를 하는 중…"
        progress = "설치 위치를 옮기는 중…"
        Task {
            let (status, out) = await shell([ctl, "move-home", dest?.path ?? "--internal"], timeout: nil, onLine: { line in
                Task { @MainActor [weak self] in self?.handleProgressLine(line) }
            })
            busy = false
            progress = ""
            resetProgress()
            let last = out.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            if status == 0 {
                await loadHomeInfo()
                notice = "설치 위치를 옮겼어요: \(homeShort)" + (homeLinked ? "\n게임할 때는 이 드라이브가 연결되어 있어야 해요." : "")
            } else {
                errorText = last.hasPrefix("오류: ") ? String(last.dropFirst(4)) : "설치 위치를 옮기지 못했어요.\n\(last)"
            }
            await refresh()
        }
    }

    // MARK: 빠른 작업

    /// 런타임, 넥슨 플러그, 게임 파일 검사 (지워진 넥슨 플러그 파일은 그 자리에서 되살려요)
    func checkFiles() {
        guard !busy else { return }
        busy = true
        progress = "파일을 검사하는 중…"
        Task {
            let (status, out) = await ctlRun("check-files", timeout: 300)
            busy = false
            progress = ""
            var lines = out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let result = lines.last(where: { $0.hasPrefix("result=") }) ?? ""
            lines.removeAll { $0.hasPrefix("result=") }
            let text = lines.map { $0.hasPrefix("## ") ? "[" + $0.dropFirst(3) + "]" : $0 }
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if status != 0 { errorText = text; return }
            notice = (result == "result=ok" ? "문제가 없어요.\n\n" : result.hasPrefix("result=bad") ? "고칠 것이 있어요.\n\n" : "") + text
            if result.hasPrefix("result=bad"), text.contains("런타임 파일") { notice! += "\n\n런타임은 엔진 탭의 런타임 검사에서 고칠 수 있어요." }
        }
    }

    /// 권장 설정: 먼저 바뀔 값만 보여 주고, 확인하면 바꿔요.
    @Published var recommendText: String?
    func previewRecommend() {
        Task {
            let (status, out) = await ctlRun("recommend", timeout: 30)
            guard status == 0 else { errorText = out.trimmingCharacters(in: .whitespacesAndNewlines); return }
            var mac = "", tier = "", tip = "", changes: [String] = []
            for line in out.split(whereSeparator: \.isNewline).map(String.init) {
                if line.hasPrefix("mac=") { mac = String(line.dropFirst(4)); continue }
                if line.hasPrefix("tier=") { tier = String(line.dropFirst(5)); continue }
                if line.hasPrefix("tip=") { tip = String(line.dropFirst(4)); continue }
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 2, parts.count < 3 || parts[2].isEmpty else { continue }   // 이미 같은 값은 빼요
                if !parts[1].isEmpty { changes.append("· " + parts[1]) }
            }
            let who = tier.isEmpty ? mac : "\(mac) (\(tier))"
            let tipText = tip.isEmpty ? "" : "\n\n직접 하면 좋은 것: \(tip)"
            if changes.isEmpty {
                notice = "이미 이 맥 \(who)의 권장 설정이에요." + tipText
            } else {
                recommendText = "\(who)에 맞춰 이렇게 바꿔요. 다음에 게임을 켤 때 적용돼요.\n\n" + changes.joined(separator: "\n") + tipText
            }
        }
    }
    func applyRecommend() {
        Task {
            let (status, out) = await ctlRun("recommend", "--apply", timeout: 30)
            await loadSettings()
            if status == 0 { notice = "권장 설정으로 바꿨어요. 다음에 게임을 켤 때 적용돼요." }
            else { errorText = out.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    /// 이 런처의 Wine 환경이 잡힌 터미널 (wine cmd, wine regedit, wine winecfg)
    func openWineTerminal() {
        Task {
            let (status, out) = await ctlRun("wine-terminal", timeout: 30)
            if status != 0 { errorText = out.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    func openGameFolder() {
        let game = appHome.appendingPathComponent("prefix/drive_c/Nexon/AzurPromilia")
        if FileManager.default.fileExists(atPath: game.appendingPathComponent("AzurPromilia.exe").path) {
            NSWorkspace.shared.open(game)
        } else {
            notice = "게임이 아직 설치되지 않았어요. 넥슨 플러그에서 설치하면 여기에 생겨요."
        }
    }

    func openDataFolder() {
        try? FileManager.default.createDirectory(at: appHome, withIntermediateDirectories: true)
        NSWorkspace.shared.open(appHome)
    }
}

// MARK: - 화면

struct ContentView: View {
    @EnvironmentObject var m: LauncherModel
    @State private var showSettings = false
    @State private var newsTab = 0   // 0 전체, 1 공지, 2 이벤트

    static let width: CGFloat = 960
    static let heroHeight: CGFloat = 412   // 제목 줄 아래부터. 그림은 제목 줄 뒤까지 이어져요.
    static let barHeight: CGFloat = 150

    var body: some View {
        Group {
            // 처음 실행: 준비(다운로드)만 보이는 화면. 다 끝나면(state가 ready가 되면) 메인 화면으로 넘어가요.
            if m.state == .needsSetup {
                setupScreen
            } else {
                VStack(spacing: 0) {
                    hero
                    bottomBar
                }
            }
        }
        .animation(.easeInOut(duration: 0.35), value: m.state == .needsSetup)
        .frame(width: Self.width, height: Self.heroHeight + Self.barHeight)
        // 배경 그림만 창 제목 줄 뒤까지 그려요 (창 버튼이 그림 위에 떠요).
        .background(alignment: .top) { heroArt.ignoresSafeArea() }
        .background(Color.black.ignoresSafeArea())
        .overlay { settingsOverlay }
        .overlay { if m.showUpdate && m.newVersion != nil { updateScreen.transition(.opacity) } }
        .animation(.easeInOut(duration: 0.25), value: m.showUpdate)
        .overlay { if m.engineTarget != nil { engineScreen.transition(.opacity) } }
        .animation(.easeInOut(duration: 0.25), value: m.engineTarget)
        .overlay { if m.showReport { reportScreen.transition(.opacity) } }
        .animation(.easeInOut(duration: 0.25), value: m.showReport)
        .preferredColorScheme(.dark)
        .alert("알림", isPresented: Binding(get: { m.notice != nil }, set: { if !$0 { m.notice = nil } })) {
            Button("확인") { m.notice = nil }
        } message: {
            Text(m.notice ?? "")
        }
    }

    // MARK: 설정 패널 (창 안에서 오른쪽에서 밀려 나와요)

    @ViewBuilder var settingsOverlay: some View {
        ZStack(alignment: .trailing) {
            if showSettings {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closeSettings() }
                    .transition(.opacity)
                SettingsPanel(close: closeSettings)
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }

    func openSettings() { withAnimation(.easeOut(duration: 0.22)) { showSettings = true } }
    func closeSettings() { withAnimation(.easeIn(duration: 0.18)) { showSettings = false } }

    // MARK: 위: 배경 그림, 로고, 상태

    /// 배경 그림 (제목 줄 높이만큼 더 길게, 위에서부터)
    var heroArt: some View {
        let h = Self.heroHeight + 40
        return ZStack {
            if m.showsSiteArt, let v = m.siteVideo {
                // 공식 사이트 첫 화면 영상. 게임 중이거나 다른 화면이 덮고 있으면 멈춰요.
                LoopingVideo(url: v, playing: !m.gameRunning && m.state != .needsSetup
                             && !m.showUpdate && m.engineTarget == nil)
                    .frame(width: Self.width, height: h)
                    .clipped()
            } else if let bg = m.backgroundArt {
                // 넥슨 그림은 위쪽에 맞춰 짜르고, 공식 사이트 그림은 가운데를 보여줘요.
                Image(nsImage: bg)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.width, height: h, alignment: m.showsSiteArt ? .center : .top)
                    .clipped()
            } else {
                LinearGradient(colors: [m.keyColor.opacity(0.9), .black], startPoint: .top, endPoint: .bottom)
            }
            // 아래쪽은 게임 색으로 이어지게, 위쪽은 창 버튼과 글자가 잘 보이게
            LinearGradient(colors: [.clear, .clear, m.keyColor.opacity(0.95)], startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.25))
        }
        .frame(width: Self.width, height: h)
    }

    var hero: some View {
        ZStack(alignment: .top) {
            topBar

            // 공식 사이트 그림 위에는 로고를 얹지 않아요 (인물 얼굴을 가려서).
            if !m.showsSiteArt { Group {
                if let logo = m.art["game_logo"] {
                    Image(nsImage: logo).resizable().aspectRatio(contentMode: .fit).frame(width: 220)
                } else {
                    Text("아주르 프로밀리아").font(.system(size: 46, weight: .black)).foregroundStyle(.white)
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 12)
            .position(x: Self.width * 0.5, y: Self.heroHeight * 0.42) }

            VStack(alignment: .leading, spacing: 6) {
                Spacer()
                notices
            }
            .frame(width: Self.width - 32, alignment: .leading)
            .padding(.bottom, 14)
        }
        .frame(width: Self.width, height: Self.heroHeight)
    }

    var topBar: some View {
        HStack(spacing: 10) {
            Text("AZUR PROMILIA LAUNCHER")
                .font(.system(size: 12, weight: .heavy))
                .tracking(1.6)
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            if m.state == .ready {
                HStack(spacing: 6) {
                    Circle().fill(m.gameRunning ? (m.throttling ? Color.orange : Color.green) : (m.running ? Color.blue : Color.gray)).frame(width: 7, height: 7)
                    Text(m.statusLine).font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.black.opacity(0.45), in: Capsule())
                .foregroundStyle(.white)
                // 게임이 켜져 있는 동안 늘 보이는 강제 종료 (YAAGL의 Force Close와 같은 자리). 멈춤을 알아채기 전에도 누를 수 있어요.
                if m.gameRunning {
                    Button("강제 종료") { m.forceQuitGame() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.red.opacity(0.85), in: Capsule())
                        .foregroundStyle(.white)
                        .help("게임이 굳었을 때 게임, 넥슨 플러그, Wine을 모두 꺼요 (⌃⌥⌘G). 저장하지 않은 진행은 사라져요.")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .frame(width: Self.width, alignment: .top)
    }

    @ViewBuilder var notices: some View {
        if let note = m.welcomeNote {
            pill(text: note, button: "닫기") { m.welcomeNote = nil }
        }
        if m.firstRun && (m.stage == "login" || m.stage == "ngm") {
            pill(text: "처음 켜는 거라 오래 걸려요. 넥슨 플러그가 화면을 처음 그리고, NGM이 자기 파일을 받고, 게임이 첫 준비를 하느라 몇 분 걸릴 수 있어요. 창을 닫지 말고 기다려 주세요.")
        }
        if m.compilingShaders && m.firstRun {
            pill(text: "게임이 그래픽(셰이더)을 처음 만드는 중이에요. 처음 가는 곳에서는 잠깐씩 끊길 수 있어요. 한 번 만들면 다음부터는 매끄러워요.")
        }
        if m.stage == "needlogin" && !m.gameRunning {
            pill(text: m.plugRunning
                    ? "게임이 켜지지 않았어요. 넥슨 플러그 창에서 직접 로그인하거나 게임시작을 눌러 주세요. 넥슨 플러그가 반응하지 않으면 종료를 누르고 다시 게임시작을 눌러 주세요. 오류가 떠 있으면 설정 → 일반 → 문제 보고를 눌러 주세요."
                    : "넥슨 플러그가 꺼져서 로그인이 끝나지 않았어요. 다시 켜서 로그인해 주세요.",
                 button: m.plugRunning ? "넥슨 플러그 보기" : "넥슨 플러그 켜기") { m.showPlug() }
        }
        if let t = m.trouble, !m.gameRunning {
            TroubleNotice(t: t)
        }
        if m.safeSession {
            pill(text: LauncherModel.safeSessionText(engine: m.engine, safeEngine: m.safeEngine))
        }
        if m.gameHung {
            pill(text: "게임이 멈춘 것 같아요. 진단을 기록 폴더에 남겼어요. 끄면 Wine도 같이 꺼져요 (⌃⌥⌘G).", button: "게임 끄기") {
                m.forceQuitGame()
            }
        }
        if let note = m.plugFixNote {
            pill(text: note, button: "닫기") { m.plugFixNote = nil }
        }
        if let note = m.forceQuitNote {
            pill(text: note, button: "기록 폴더") { m.openLogs(); m.forceQuitNote = nil }
        }
        if let done = m.updateDone {
            pill(text: done, button: "닫기") { m.updateDone = nil }
        }
        if let v = m.newVersion {
            if m.updating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("v\(v)을 받는 중이에요. 다 받으면 런처가 다시 열려요").font(.callout)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.white)
            } else if let e = m.updateError {
                pill(text: "업데이트하지 못했어요: \(e)", button: "받으러 가기") {
                    if let u = m.newVersionURL { NSWorkspace.shared.open(u) }
                }
            } else {
                pill(text: "새 버전 v\(v)이 나왔어요 (지금 v\(m.appVersion))", button: "업데이트") { m.selfUpdate() }
            }
        }
        if m.stale {
            pill(text: "비정상으로 꺼진 Wine 프로세스가 남아 있어요", button: "정리하기") { m.stop() }
        }
        switch m.downloadState {
        case "downloading": pill(text: "게임을 받는 중 · \(m.gameGB)GB / 약 82GB (넥슨 플러그는 닫지 마세요)")
        case "stalled": pill(text: "다운로드가 2분 넘게 멈춰 있어요 (\(m.gameGB)GB)")
        case "stopped": pill(text: "다운로드가 멈췄어요 (\(m.gameGB)GB). 넥슨 플러그에서 설치(이어받기)를 눌러 주세요",
                              button: m.running ? nil : "넥슨 플러그 열기") { m.launchPlug() }
        default: EmptyView()
        }
        if m.busy && m.setupStarted != nil {
            setupCard
        } else if m.busy && !m.progress.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(m.progress).font(.callout).lineLimit(2)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        }
        if let e = m.errorText {
            pill(text: e, button: "닫기") { m.errorText = nil }
        }
    }

    // MARK: 업데이트 화면 (처음 준비 화면과 같은 모양)

    /// 엔진 받기 화면: 받을 파일이 있는 엔진을 골랐을 때 떠요. 받을 것을 알리고, 다운로드를 눌러야 받아요.
    // MARK: 문제 보고 미리 보기

    var reportScreen: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Text("문제 보고 미리 보기").font(.system(size: 24, weight: .bold))
                Text("GitHub 이슈는 누구나 볼 수 있어요. 보내기 전에 훑어보고, 보이고 싶지 않은 부분은 빼거나 오른쪽에서 줄을 지워 주세요.")
                    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                Text("로그인 토큰, 이메일, 맥 사용자 이름은 가려져 있어요. 맥 기종, 설정, CPU를 많이 쓰는 프로그램 이름, 최근 기록, 시스템 멈춤 기록(종류와 시각, 까닭)은 들어 있어요.")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                Text("넣을 부분").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7)).padding(.top, 4)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("요약 (런처·macOS 버전, 맥, 설정)", isOn: .constant(true)).disabled(true)
                        ForEach(m.reportSections.filter { !$0.title.isEmpty }) { s in
                            Toggle(s.title, isOn: Binding(get: { s.include }, set: { _ in m.toggleReportSection(s.id) }))
                        }
                    }
                    .toggleStyle(.checkbox).font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("부분을 넣거나 빼면 오른쪽에서 직접 고친 내용은 처음으로 돌아가요.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                HStack(spacing: 8) {
                    PanelButton(title: "취소") { m.showReport = false }
                    PanelButton(title: "복사하고 양식 열기") { m.sendReport() }
                }
            }
            .frame(width: 300, alignment: .leading)
            TextEditor(text: $m.reportText)
                .font(.system(size: 11, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 32).padding(.vertical, 28)
        .frame(width: Self.width, height: Self.heroHeight + Self.barHeight, alignment: .topLeading)
        .background { fullArtBackground }
        .foregroundStyle(.white)
    }

    var engineScreen: some View {
        let to = m.engineTarget ?? "default"
        return TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 0) {
                Text("AZUR PROMILIA LAUNCHER")
                    .font(.system(size: 12, weight: .heavy)).tracking(1.6)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.top, 4)
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(m.engineChanging ? "엔진을 바꾸는 중이에요" : "\(LauncherModel.engineTitle(to)) 엔진을 받아요")
                            .font(.system(size: 28, weight: .bold))
                        Text("\(LauncherModel.engineTitle(m.engineInstalled)) 엔진  →  \(LauncherModel.engineTitle(to)) 엔진")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                        Text("이 엔진은").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                            .padding(.top, 4)
                        Text(LauncherModel.engineAbout(to))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("엔진을 바꾸면 전에 쓰던 엔진의 파일은 지우고 새 엔진을 깔아요. 설정과 게임은 그대로예요. 설정 → 엔진에서 언제든 다시 바꿀 수 있어요.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 400, alignment: .leading)
                    Group {
                        if m.engineChanging {
                            engineProgressPanel(now: ctx.date)
                        } else {
                            engineIntroPanel(to)
                        }
                    }
                    .frame(width: 440)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 28)
            .frame(width: Self.width, height: Self.heroHeight + Self.barHeight, alignment: .topLeading)
            .background { fullArtBackground }
            .foregroundStyle(.white)
        }
    }

    func engineFileRow(_ title: String, _ from: String, _ bytes: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(from).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 8)
            Text(Self.size(bytes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
        }
    }

    func engineIntroPanel(_ to: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("받을 파일").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
            if m.enginePackageBytes > 0 {
                engineFileRow("\(LauncherModel.engineTitle(to)) 엔진\(m.engineRevs[to].map { " (\($0))" } ?? "")",
                              "이 런처의 GitHub 릴리스", m.enginePackageBytes)
            }
            if m.engineRuntimeBytes > 0 {
                engineFileRow("Wine + DXMT 런타임", "기본 엔진의 파일을 꺼내는 데 써요 · 이 런처의 GitHub 릴리스", m.engineRuntimeBytes)
            }
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
            HStack {
                Text("모두").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(Self.size(m.enginePackageBytes + m.engineRuntimeBytes))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            Text("받은 파일이 GitHub에 올라간 것과 같은지(체크섬) 확인한 뒤 깔아요.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            if let e = m.engineError {
                Text("엔진을 바꾸지 못했어요: \(e)").font(.system(size: 12)).foregroundStyle(Color(hex: "#ff8a80"))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Spacer(minLength: 4)
            HStack(spacing: 12) {
                BigButton(title: m.engineError == nil ? "다운로드" : "다시 시도", enabled: !m.busy) { m.startEngineDownload() }
                Button("취소") { m.engineTarget = nil }
                    .buttonStyle(.plain).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 12)
            }
        }
        .padding(20)
        .frame(height: 380, alignment: .topLeading)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }

    func engineProgressPanel(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("엔진 바꾸기").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                if let start = m.setupStarted {
                    Text("\(Self.duration(now.timeIntervalSince(start)))째")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                }
            }
            Text(m.setupTitle.isEmpty ? "준비하는 중…" : m.setupTitle)
                .font(.system(size: 17, weight: .semibold)).lineLimit(2)
            if !m.dlName.isEmpty, m.dlTotal > 0 {
                ProgressView(value: min(m.dlDone, m.dlTotal), total: m.dlTotal).progressViewStyle(.linear).tint(.white)
                Text(downloadLine).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
            } else {
                ProgressView().progressViewStyle(.linear).tint(.white)
            }
            Spacer(minLength: 8)
            Text("다 되면 이 화면이 닫혀요. 그동안 런처를 끄지 마세요.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        }
        .padding(20)
        .frame(height: 380, alignment: .topLeading)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }

    var updateScreen: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 0) {
                Text("AZUR PROMILIA LAUNCHER")
                    .font(.system(size: 12, weight: .heavy)).tracking(1.6)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.top, 4)
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(m.updating ? "업데이트하는 중이에요" : "새 버전이 나왔어요")
                            .font(.system(size: 28, weight: .bold))
                        Text("v\(m.appVersion)  →  v\(m.newVersion ?? "")")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                        Text("바뀐 점").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                            .padding(.top, 4)
                        ScrollViewReader { proxy in
                            ScrollView {
                                Text(Self.notesText(m.newVersionNotes))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .id("notes-top")
                            }
                            .onAppear { proxy.scrollTo("notes-top", anchor: .top) }   // 바뀐 점은 처음부터 보이게
                        }
                        .frame(height: 230)
                        if let u = m.newVersionURL {
                            Button("릴리스 페이지에서 보기") { NSWorkspace.shared.open(u) }
                                .buttonStyle(.link).font(.system(size: 12))
                        }
                    }
                    .frame(width: 400, alignment: .leading)
                    Group {
                        if m.updating {
                            updateProgressPanel(now: ctx.date)
                        } else {
                            updateIntroPanel
                        }
                    }
                    .frame(width: 440)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 28)
            .frame(width: Self.width, height: Self.heroHeight + Self.barHeight, alignment: .topLeading)
            .background { fullArtBackground }
            .foregroundStyle(.white)
        }
    }

    /// 릴리스 노트(마크다운 일부)를 읽기 쉬운 글로: "### 제목"은 굵게, "- "는 점, **굵게**와 `코드`는 그대로 강조
    static func notesText(_ md: String) -> AttributedString {
        var out = AttributedString()
        for raw in md.components(separatedBy: "\n") {
            var line = raw
            var heading = false
            if line.hasPrefix("## ") {   // 버전을 건너뛰어 릴리스가 여럿일 때 버전마다 붙는 제목
                var part = AttributedString(String(line.dropFirst(3)))
                part.font = .system(size: 15, weight: .heavy)
                if !out.characters.isEmpty { out.append(AttributedString("\n")) }
                out.append(part); out.append(AttributedString("\n"))
                continue
            }
            if line.hasPrefix("### ") { line = String(line.dropFirst(4)); heading = true }
            else if line.hasPrefix("- ") { line = "•  " + line.dropFirst(2) }
            else if line.hasPrefix("  - ") { line = "     ◦  " + line.dropFirst(4) }
            var part = (try? AttributedString(markdown: line)) ?? AttributedString(line)
            if heading {
                part.font = .system(size: 13.5, weight: .bold)
                if !out.characters.isEmpty { out.append(AttributedString("\n")) }
            }
            out.append(part)
            out.append(AttributedString("\n"))
        }
        return out
    }

    var updateIntroPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("받을 파일").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("런처 v\(m.newVersion ?? "")").font(.system(size: 13, weight: .medium))
                    Text("이 런처의 GitHub 릴리스").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 8)
                Text(m.newVersionBytes > 0 ? Self.size(m.newVersionBytes) : "약 2MB")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
            }
            if !m.newVersionDownloads.isEmpty {
                Text("업데이트한 뒤 처음 켤 때 더 받는 것").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color(hex: "#ffcc80")).padding(.top, 2)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(m.newVersionDownloads.enumerated()), id: \.offset) { _, d in
                            Text((try? AttributedString(markdown: "•  " + d)) ?? AttributedString("•  " + d))
                                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 96)
            } else if m.newVersionDownloadsKnown {
                Text("더 받을 것은 없어요. 런타임과 엔진은 그대로예요.")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.7))
            }
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
            Text("받은 파일이 GitHub에 올라간 것과 같은지(체크섬), 서명이 맞는지 확인한 뒤 바꿔요. 업데이트하면 런처가 잠깐 꺼졌다가 다시 열려요. 설정과 게임은 그대로예요.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            if m.gameRunning {
                Text("게임을 끈 뒤에 업데이트할 수 있어요.").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(hex: "#ffcc80"))
            }
            if let e = m.updateError {
                Text("업데이트하지 못했어요: \(e)").font(.system(size: 12)).foregroundStyle(Color(hex: "#ff8a80"))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Spacer(minLength: 4)
            HStack(spacing: 12) {
                BigButton(title: m.updateError == nil ? "업데이트" : "다시 시도", enabled: !m.gameRunning) { m.startSelfUpdate() }
                Button("나중에") { m.showUpdate = false }
                    .buttonStyle(.plain).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 12)
            }
        }
        .padding(20)
        .frame(height: 380, alignment: .topLeading)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }

    func updateProgressPanel(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("업데이트").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                if let start = m.setupStarted {
                    Text("\(Self.duration(now.timeIntervalSince(start)))째")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                }
            }
            Text(m.setupTitle.isEmpty ? "준비하는 중…" : m.setupTitle)
                .font(.system(size: 17, weight: .semibold)).lineLimit(2)
            if !m.dlName.isEmpty, m.dlTotal > 0 {
                ProgressView(value: min(m.dlDone, m.dlTotal), total: m.dlTotal).progressViewStyle(.linear).tint(.white)
                Text(downloadLine).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
            } else {
                ProgressView().progressViewStyle(.linear).tint(.white)
            }
            Spacer(minLength: 8)
            Text("다 되면 런처가 꺼졌다가 새 버전으로 다시 열려요. 그동안 런처를 끄지 마세요.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        }
        .padding(20)
        .frame(height: 380, alignment: .topLeading)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }

    /// 처음 준비 화면과 업데이트 화면의 배경: 게임 그림을 창 전체에, 왼쪽 글자 뒤는 더 어둡게
    var fullArtBackground: some View {
        ZStack {
            if let bg = m.backgroundArt {
                Image(nsImage: bg).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: Self.width, height: Self.heroHeight + Self.barHeight + 40).clipped()
            } else {
                LinearGradient(colors: [m.keyColor.opacity(0.9), .black], startPoint: .top, endPoint: .bottom)
            }
            LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.black.opacity(0.7), .black.opacity(0.35), .clear],
                           startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5))
        }
        .ignoresSafeArea()
    }

    // MARK: 처음 준비 화면 (런처를 처음 열었을 때 전체 창)

    static let setupStepNames = ["Wine + DXMT 런타임", "Wine 환경 준비", "WebView2 런타임", "넥슨 플러그 설치", "NGM 설치", "호환 설정"]

    var setupScreen: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 0) {
                Text("AZUR PROMILIA LAUNCHER")
                    .font(.system(size: 12, weight: .heavy)).tracking(1.6)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.top, 4)
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 32) {
                    setupStepList
                        .frame(width: 380, alignment: .leading)
                    Group {
                        if !m.busy && m.setupStarted == nil && m.errorText == nil {
                            setupIntroPanel
                        } else {
                            setupProgressPanel(now: ctx.date)
                        }
                    }
                    .frame(width: 456)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 28)
            .frame(width: Self.width, height: Self.heroHeight + Self.barHeight, alignment: .topLeading)
            .background { fullArtBackground }
            .foregroundStyle(.white)
        }
    }

    var setupStepList: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(m.errorText != nil && !m.busy ? "준비하다가 멈췄어요"
                 : m.setupFresh ? (m.busy ? "처음 준비하는 중이에요" : "처음 준비가 필요해요")
                 : (m.busy ? "업데이트하는 중이에요" : "실행 도구 업데이트가 필요해요"))
                .font(.system(size: 28, weight: .bold))
            Text(m.setupFresh ? "게임을 실행할 도구(Wine, 넥슨 플러그 등)를 받아 설치해요. 처음 한 번만 하고, 다 끝나면 런처 화면으로 넘어가요."
                              : "새 런처에 맞는 실행 도구(Wine 런타임 등)가 필요해요. 바뀐 것만 받고, 다 끝나면 런처 화면으로 넘어가요.")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(Self.setupStepNames.enumerated()), id: \.offset) { i, name in
                    let n = i + 1
                    let done = m.setupStep > n || (m.setupStep == n && !m.busy && m.errorText == nil)
                    let current = m.busy && m.setupStep == n
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(done ? Color.white : Color.clear)
                                .overlay(Circle().strokeBorder(.white.opacity(done || current ? 0.9 : 0.35), lineWidth: 1.5))
                                .frame(width: 22, height: 22)
                            if current {
                                ProgressView().controlSize(.mini).tint(.white)
                            } else {
                                Text("\(n)").font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(done ? Color.black : .white.opacity(0.6))
                            }
                        }
                        Text(name)
                            .font(.system(size: 14, weight: current ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(done || current ? 1 : 0.55))
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    /// 받을 파일 (이름, 받는 곳, 크기). azurctl.sh의 setup이 받는 것과 같아야 해요.
    static let setupDownloads: [(id: String, name: String, from: String, mb: Int)] = [
        ("runtime", "Wine + DXMT 런타임", "이 런처의 GitHub 릴리스", 296),
        ("mono", "Wine Mono (.NET 실행용)", "WineHQ", 40),
        ("webview2", "WebView2 런타임 (넥슨 플러그 화면)", "Microsoft", 200),
        ("plug", "넥슨 플러그", "넥슨 공식 서버", 182),
        ("ngm", "NGM (게임 실행기)", "넥슨 공식 서버", 10),
    ]

    /// 처음 준비 전: 무엇을 어디서 얼마나 받는지 알리고, 다운로드를 눌러야 시작해요.
    var setupIntroPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("받을 파일").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
            let items = Self.setupDownloads.filter { m.setupNeed.contains($0.id) }
            VStack(spacing: 7) {
                ForEach(items, id: \.id) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(.system(size: 13, weight: .medium))
                            Text(item.from).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer(minLength: 8)
                        Text("약 \(item.mb)MB").font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                    }
                }
                if items.isEmpty {
                    Text("받을 파일이 없어요. 이미 있는 파일로 다시 설정만 해요.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
            HStack {
                Text("합계").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("약 \(items.reduce(0) { $0 + $1.mb })MB 받기" + (m.setupFresh ? " · 설치하면 약 5GB" : ""))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            Text(m.setupFresh ? "게임 본편(약 82GB)은 준비가 끝난 뒤 넥슨 플러그에서 받아요. 이미 있는 파일은 다시 받지 않아요."
                              : "받은 게임, 로그인, 설정은 그대로예요.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            BigButton(title: "다운로드", enabled: !m.busy) { m.setup() }
        }
        .padding(20)
        .frame(height: 380, alignment: .topLeading)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }

    func setupProgressPanel(now: Date) -> some View {
        let s = m.setupStep, total = max(m.setupSteps, 1)
        let frac = m.dlTotal > 0 ? min(m.dlDone / m.dlTotal, 1) : 0
        let overall = s > 0 ? (Double(s - 1) + frac) / Double(total) : 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(s > 0 ? "\(s)/\(total)단계" : "준비 중")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                if let start = m.setupStarted {
                    Text("\(Self.duration(now.timeIntervalSince(start)))째")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                }
            }
            ProgressView(value: overall).progressViewStyle(.linear).tint(.white)
            Text(m.setupTitle.isEmpty ? "준비를 시작해요…" : m.setupTitle)
                .font(.system(size: 17, weight: .semibold)).lineLimit(2)
                .padding(.top, 6)
            if !m.dlName.isEmpty {
                if m.dlTotal > 0 {
                    ProgressView(value: min(m.dlDone, m.dlTotal), total: m.dlTotal).progressViewStyle(.linear).tint(.white)
                } else {
                    ProgressView().progressViewStyle(.linear).tint(.white)
                }
                Text(downloadLine).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
            } else if let note = m.setupNote {
                Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let e = m.errorText, !m.busy {
                Text(e).font(.system(size: 12)).foregroundStyle(Color(hex: "#ff8a80"))
                    .lineLimit(5).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("다시 시도") { m.errorText = nil; m.setup() }
                    Button("문제 보고") { m.report() }
                    Button("기록 폴더") { m.openLogs() }
                }
                .controlSize(.large)
            } else {
                Text("인터넷 속도에 따라 5~10분쯤 걸려요. 끝날 때까지 런처를 끄지 마세요.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(20)
        .frame(height: 380, alignment: .topLeading)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }

    /// 처음 준비 / 런타임 받기 진행: 단계, 지금 하는 일, 받는 파일의 막대·크기·속도·남은 시간
    var setupCard: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(m.setupStep > 0 ? "처음 준비 · \(m.setupStep)/\(m.setupSteps)단계" : (m.setupHeading ?? "준비 중"))
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    if let start = m.setupStarted {
                        Text("\(Self.duration(ctx.date.timeIntervalSince(start)))째")
                            .font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                    }
                }
                Text(m.setupTitle).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                if !m.dlName.isEmpty {
                    if m.dlTotal > 0 {
                        ProgressView(value: min(m.dlDone, m.dlTotal), total: m.dlTotal).progressViewStyle(.linear).tint(.white)
                    } else {
                        ProgressView().progressViewStyle(.linear).tint(.white)
                    }
                    Text(downloadLine).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                } else if let note = m.setupNote {
                    ProgressView().progressViewStyle(.linear).tint(.white)
                    Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("처음 한 번만 해요. 인터넷 속도에 따라 5~10분쯤 걸려요. 끝날 때까지 런처를 끄지 마세요.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: 640, alignment: .leading)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(.white)
        }
    }

    var downloadLine: String {
        var s = "\(m.dlName) 받는 중 · \(Self.size(m.dlDone))"
        if m.dlTotal > 0 { s += " / \(Self.size(m.dlTotal)) (\(Int(m.dlDone / m.dlTotal * 100))%)" }
        if m.dlRate > 1 {
            s += " · \(Self.size(m.dlRate))/s"
            if m.dlTotal > m.dlDone { s += " · 약 \(Self.duration((m.dlTotal - m.dlDone) / m.dlRate)) 남음" }
        }
        return s
    }

    static func size(_ b: Double) -> String {
        b >= 1_000_000_000 ? String(format: "%.1fGB", b / 1_000_000_000)
            : b >= 1_000_000 ? String(format: "%.0fMB", b / 1_000_000)
            : String(format: "%.0fKB", b / 1_000)
    }

    static func duration(_ t: Double) -> String {
        let s = max(0, Int(t.rounded()))
        return s >= 60 ? "\(s / 60)분 \(s % 60)초" : "\(s)초"
    }

    func pill(text: String, button: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(text).font(.callout).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            if let button, let action { Button(button, action: action).controlSize(.small) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .foregroundStyle(.white)
        .frame(maxWidth: 640, alignment: .leading)
    }

    // MARK: 아래: 소식, 제목, 게임시작

    var bottomBar: some View {
        HStack(spacing: 20) {
            newsCard

            VStack(alignment: .leading, spacing: 7) {
                Text("아주르 프로밀리아").font(.system(size: 24, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if m.state == .ready, let t = m.playTimeLine {
                    Label(t, systemImage: "clock")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .help("게임을 켜 둔 시간이에요. 이 맥에만 적어 두고 어디에도 보내지 않아요.")
                }
                if m.state == .ready {
                    HStack(spacing: 12) {
                        Button(m.plugRunning ? "넥슨 플러그 보기" : "넥슨 플러그만 열기") {
                            m.showPlug()
                        }
                        .disabled(m.acting || (!m.plugRunning && m.startBlockedReason != nil))
                        Button("종료") { m.stop() }.disabled(m.acting || !(m.running || m.stale))
                        Button("디스코드") { NSWorkspace.shared.open(LauncherModel.discordURL) }
                            .help("런처 디스코드 서버 초대 링크를 브라우저로 열어요 (초대 코드 y9mxJv2ctT)")
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                    .tint(.white.opacity(0.85))
                }
            }
            .foregroundStyle(.white)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                startButton
                Button { openSettings() } label: {
                    Text("설정").font(.system(size: 15, weight: .semibold))
                        .frame(width: 58, height: 58)
                        .background(.white.opacity(showSettings ? 0.24 : 0.12), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .focusable(false)
                .foregroundStyle(.white.opacity(0.85))
                .help("설정")
            }
        }
        .padding(.horizontal, 22)
        .frame(width: Self.width, height: Self.barHeight)
        .background(LinearGradient(colors: [m.keyColor, m.keyColor.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        .background(Color.black)
    }

    /// 넥슨 플러그 게임 화면처럼 커뮤니티 소식 세 줄 (전체 / 공지 / 이벤트)
    var newsCard: some View {
        let tabs = ["전체", "공지", "이벤트"]
        let items = Array(m.news.filter { item in
            switch newsTab {
            case 1: return item.board.contains("공지")
            case 2: return item.board.contains("이벤트")
            default: return true
            }
        }.prefix(3))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text("소식").font(.system(size: 13, weight: .bold)).padding(.trailing, 6)
                ForEach(tabs.indices, id: \.self) { i in
                    Button { newsTab = i } label: {
                        Text(tabs[i])
                            .font(.system(size: 11, weight: newsTab == i ? .semibold : .regular))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(newsTab == i ? Color.white.opacity(0.18) : .clear, in: Capsule())
                            .foregroundStyle(.white.opacity(newsTab == i ? 1 : 0.6))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                }
                Spacer(minLength: 4)
                Button {
                    if let u = URL(string: "https://azurpromilia.nexon.com/news/notice") { NSWorkspace.shared.open(u) }
                } label: {
                    Text("더보기")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("아주르 프로밀리아 커뮤니티를 브라우저로 열어요")
            }
            .padding(.horizontal, 6)

            if items.isEmpty {
                Text(m.news.isEmpty ? (m.newsFailed ? "소식을 불러오지 못했어요" : "소식을 불러오는 중…") : "새 글이 없어요")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 1) {
                    ForEach(items) { NewsRow(item: $0) }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 7).padding(.vertical, 9)
        .frame(width: 330, height: 116, alignment: .top)
        .background(.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.1)))
        .foregroundStyle(.white)
    }

    var subtitle: String {
        switch m.state {
        case .checking: return "확인하는 중…"
        case .needsSetup: return "처음 실행이라 준비가 필요해요 (Wine 런타임, WebView2, 넥슨 플러그, NGM)"
        case .ready: return "판타지 월드 RPG · 런처 v\(m.appVersion)"
        case .noDrive: return "설치 위치 드라이브가 연결되어 있지 않아요 · \(m.homeShort)"
        }
    }

    @ViewBuilder var startButton: some View {
        switch m.state {
        case .checking:
            BigButton(title: "확인 중…", enabled: false) {}
        case .needsSetup:
            BigButton(title: m.busy ? "준비하는 중…" : "준비 시작", enabled: !m.busy) { m.setup() }
        case .noDrive:
            BigButton(title: "드라이브를 연결해 주세요", enabled: false) {}
        case .ready:
            if m.gameRunning {
                BigButton(title: "게임 실행 중", enabled: false) {}
            } else if m.startBlockedReason != nil {
                // 엔진을 바꾸거나 런처가 다른 작업을 하는 동안에는 켜지 않아요 (startBlockedReason)
                BigButton(title: m.engineChanging || m.engineTarget != nil ? "엔진 바꾸는 중…" : "작업 중…", enabled: false) {}
            } else if m.stage == "needlogin" {
                BigButton(title: m.acting ? "여는 중…" : "넥슨 플러그에서 로그인", enabled: !m.acting) { m.showPlug() }
            } else if m.stage != "none" && !m.acting {
                BigButton(title: m.stage == "ngm" ? "게임 켜는 중…" : "로그인 중…", enabled: false) {}
            } else {
                BigButton(title: m.acting ? "처리 중…" : "게임시작", enabled: !m.acting) { m.play() }
            }
        }
    }
}

/// 넥슨 플러그의 파란 게임시작 버튼과 비슷한 큰 버튼
struct BigButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 19, weight: .bold))
            }
            .frame(width: 222, height: 58)
            .foregroundStyle(.white.opacity(enabled ? 1 : 0.7))
            .background(
                LinearGradient(colors: enabled
                               ? [Color(hex: hover ? "#5cc2ff" : "#46b4ff"), Color(hex: hover ? "#2f95f5" : "#1f86ec")]
                               : [Color.white.opacity(0.22), Color.white.opacity(0.14)],
                               startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 5))
            .shadow(color: .black.opacity(enabled ? 0.3 : 0), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!enabled)
        .onHover { hover = $0 }
    }
}

/// 소식 카드의 한 줄: [게시판] 제목 날짜. 누르면 브라우저로 글을 열어요.
struct NewsRow: View {
    let item: NewsItem
    @State private var hover = false
    static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM.dd"
        return f
    }()

    var body: some View {
        Button {
            if let u = item.url { NSWorkspace.shared.open(u) }
        } label: {
            HStack(spacing: 8) {
                Text(item.shortBoard)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .frame(width: 44)
                    .padding(.vertical, 2)
                    .background(item.badgeColor.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(item.badgeColor)
                Text(item.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Text(Self.dateFormat.string(from: item.date))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(hover ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
        .help(item.title)
    }
}

/// 톱니바퀴로 여는 설정. 시트 대신 런처 창 안에서 오른쪽에서 밀려 나와요. 흰 바탕에 게임 색(파랑)을 포인트로 써요.
struct SettingsPanel: View {
    @EnvironmentObject var m: LauncherModel
    let close: () -> Void
    @State private var confirmUninstall = false
    @State private var confirmRollback = false
    /// 설치 위치: 고른 새 폴더 (nil이 아니면 확인 창을 띄워요), 내장 디스크로 되돌리기 확인
    @State private var moveDest: URL?
    @State private var confirmMoveBack = false
    /// 직접 고친 숫자 칸 (패널을 닫을 때 Enter를 안 눌렀어도 저장해요)
    @State private var edited: Set<String> = []

    static let accent = Color(hex: "#1f6fb5")
    static let ink = Color(hex: "#1b2230")
    static let sub = Color(hex: "#6b7280")
    static let width: CGFloat = 430

    enum Tab: String, CaseIterable {
        case general = "일반", game = "게임", engine = "엔진", license = "라이선스"
    }
    /// 마지막으로 본 탭 (다음에 설정을 열 때 그 탭으로)
    @AppStorage("settingsTab") private var tab: Tab = .general

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch tab {
                    case .general: generalTab
                    case .game: gameTab
                    case .engine: engineTab
                    case .license: licenseTab
                    }

                    if let e = m.errorText {
                        Text(e)
                            .font(.system(size: 12))
                            .foregroundStyle(Color(hex: "#d93a2b"))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("비공식 런처 · 계정 제재 위험은 본인 책임이에요 · v\(m.appVersion)")
                        Text("게임 그림과 소식은 넥슨 공개 API에서, 배경 영상은 공식 사이트에서 받아 이 맥에만 저장해요.")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.black.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .foregroundStyle(Self.ink)
        .background(background.ignoresSafeArea())
        .environment(\.colorScheme, .light)   // 스위치, 선택 막대, 입력 칸도 밝은 모양으로
        .overlay(alignment: .leading) {
            Rectangle().fill(.black.opacity(0.08)).frame(width: 1).ignoresSafeArea()
        }
        .onDisappear { commitNumbers() }
        .alert("설치 위치를 옮길까요?", isPresented: Binding(get: { moveDest != nil }, set: { if !$0 { moveDest = nil } })) {
            Button("옮기기") { if let d = moveDest { m.moveHome(to: d) }; moveDest = nil }
            Button("취소", role: .cancel) {}
        } message: {
            Text("\(moveDest?.path ?? "") 안에 'Azur Promilia Launcher' 폴더를 만들어 옮겨요. 약 \(String(format: "%.0f", Double(m.homeKB) / 1_048_576))GB라 다른 디스크면 시간이 걸려요. 다 옮긴 걸 확인한 뒤에 원래 자리의 파일을 지워요.\n\n옮기는 동안 드라이브를 빼거나 맥을 끄지 마세요. 옮긴 뒤에는 그 드라이브가 연결되어 있어야 게임을 켤 수 있어요.")
        }
        .confirmationDialog("내장 디스크로 되돌릴까요?", isPresented: $confirmMoveBack) {
            Button("되돌리기") { m.moveHome(to: nil) }
            Button("취소", role: .cancel) {}
        } message: {
            Text("런처 데이터를 원래 자리(~/Library/Application Support)로 옮기고, 다른 디스크의 폴더는 지워요. 내장 디스크에 약 \(String(format: "%.0f", Double(m.homeKB) / 1_048_576))GB가 비어 있어야 해요.")
        }
        .alert("권장 설정으로 바꿀까요?", isPresented: Binding(get: { m.recommendText != nil }, set: { if !$0 { m.recommendText = nil } })) {
            Button("바꾸기") { m.applyRecommend() }
            Button("취소", role: .cancel) {}
        } message: {
            Text(m.recommendText ?? "")
        }
        .confirmationDialog("런처를 v\(m.previousVersion ?? "")으로 되돌릴까요?", isPresented: $confirmRollback) {
            Button("되돌리기") { m.rollbackLauncher() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("업데이트하기 전 런처(v\(m.previousVersion ?? ""))로 바꾸고 다시 열어요. 설정, 게임, 로그인은 그대로예요. 새 버전은 업데이트 버튼으로 다시 받을 수 있어요.")
        }
        .confirmationDialog("저장 공간을 정리할까요?", isPresented: $m.showCleanup) {
            Button("정리하기 (\(LauncherModel.byteText(m.cleanupItems.reduce(0) { $0 + $1.bytes })))") { m.applyCleanup() }
            Button("취소", role: .cancel) {}
        } message: {
            Text(m.cleanupItems.map { "· \($0.label): \(LauncherModel.byteText($0.bytes))" }.joined(separator: "\n")
                 + "\n\n게임, 설정, 지금 쓰는 런타임과 엔진은 건드리지 않아요. 옛 셰이더 캐시를 지우면 그 엔진으로 돌아갈 때 처음 몇 번은 더 끊길 수 있어요.")
        }
        .confirmationDialog("런처를 지울까요?", isPresented: $confirmUninstall) {
            Button("게임은 남기고 지우기") { m.uninstall(keepGame: true) }
            Button("게임까지 모두 지우기", role: .destructive) { m.uninstall(keepGame: false) }
            Button("취소", role: .cancel) {}
        } message: {
            Text("Wine, 넥슨 플러그, 설정, 기록을 지워요. 게임을 남기면 다시 준비할 때 받지 않고 그대로 써요. 게임까지 지우면 되돌릴 수 없어요 (약 82GB).")
        }
    }

    // MARK: 탭

    /// macOS 분할 컨트롤 모양: 옅은 바탕 위에 고른 탭만 흰 바탕. ⌘1~⌘4로도 바꿔요.
    var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in
                let on = tab == t
                Button { withAnimation(.easeOut(duration: 0.15)) { tab = t } } label: {
                    Text(t.rawValue).font(.system(size: 12, weight: on ? .semibold : .medium))
                    .foregroundStyle(on ? Self.accent : Self.sub)
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 6).fill(.white)
                                .shadow(color: .black.opacity(0.12), radius: 1.5, y: 0.5)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .focusable(false)
                .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                .help("\(t.rawValue) (⌘\(i + 1))")
            }
        }
        .padding(2)
        .background(Color(hex: "#eceff3"), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
    }

    @ViewBuilder var generalTab: some View {
        section("런처") {
            row("런처를 열면 바로 게임 시작", "넥슨 플러그는 숨긴 채로 로그인하고 게임을 켜요.",
                $m.autoPlay) { m.save("auto_play", $0) }
            line
            row("메뉴 막대 아이콘", "상태를 보고, 게임 바로 시작·종료·스크린샷을 해요.", $m.menuBar) { _ in }
            line
            row("스크린샷 단축키 ⌘⇧9", "게임 화면만 사진 › Azur Promilia 폴더에 저장해요. 처음 한 번 화면 기록 권한을 물어요.",
                $m.screenshotKey) { m.save("screenshot_key", $0) }
            Button("스크린샷 폴더 열기") { m.openScreenshots() }
                .controlSize(.small)
                .padding(.horizontal, 14).padding(.bottom, 10)
            line
            row("움직이는 배경", "넥슨 플러그 그림 대신 공식 사이트 첫 화면 영상을 배경으로 틀어요. 켜면 영상을 받아요. 게임 중에는 멈춰요.",
                $m.videoBackground) { on in if on { Task { await m.loadSiteArt() } } }
            if m.videoBackground && (m.loadingSiteArt || m.videoFailed) && m.siteVideo == nil {
                Text(m.loadingSiteArt ? "영상을 받는 중이에요. 다 받으면 배경이 바뀌어요."
                     : "영상을 받지 못했어요. 인터넷을 확인하고 껐다가 다시 켜 주세요.")
                    .font(.system(size: 11)).foregroundStyle(Self.sub)
                    .padding(.horizontal, 14).padding(.bottom, 10)
            }
        }

        section("버전") {
            HStack {
                label("런처 v\(m.appVersion)",
                      m.updateCheckNote ?? (m.newVersion.map { "새 버전 v\($0)이 나왔어요." } ?? "켤 때와 켜 둔 동안 6시간마다 새 버전을 확인해요."),
                      restart: false)
                Spacer(minLength: 8)
                if m.newVersion != nil {
                    PanelButton(title: m.updating ? "받는 중…" : "업데이트", compact: true) { m.selfUpdate() }
                        .disabled(m.updating)
                        .fixedSize()
                } else {
                    PanelButton(title: "지금 확인", compact: true) { m.checkNow() }
                        .disabled(m.updateCheckNote == "확인하는 중…")
                        .fixedSize()
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }

        section("설치 위치") {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.homeLinked ? "다른 디스크" : "내장 디스크 (기본)").font(.system(size: 13, weight: .medium))
                    Text(m.homeShort.isEmpty ? "확인하는 중…" : m.homeShort)
                        .font(.system(size: 11)).foregroundStyle(Self.sub)
                        .lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                    if m.homeKB > 0 {
                        Text("Wine, 넥슨 플러그, 게임 · \(String(format: "%.1f", Double(m.homeKB) / 1_048_576))GB")
                            .font(.system(size: 11)).foregroundStyle(Self.sub)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    PanelButton(title: "옮기기…", compact: true) { pickMoveFolder() }
                        .fixedSize()
                    if m.homeLinked {
                        PanelButton(title: "내장 디스크로", compact: true) { confirmMoveBack = true }
                            .fixedSize()
                    }
                }
                .disabled(m.busy || m.running || m.state == .checking)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            line
            VStack(alignment: .leading, spacing: 4) {
                Text("옮기기 전에").font(.system(size: 11, weight: .semibold)).foregroundStyle(Self.ink.opacity(0.75))
                ForEach([
                    "APFS나 Mac OS 확장 형식의 디스크만 돼요. exFAT·NTFS는 막아 뒀어요 (디스크 유틸리티에서 형식을 볼 수 있어요).",
                    "외장 SSD를 권장해요. USB 하드디스크는 로딩과 맵 이동이 많이 느려져요.",
                    "옮기는 데 디스크 속도에 따라 수십 분 걸려요. 그동안 드라이브를 빼거나 맥을 끄지 마세요.",
                    "옮긴 뒤에는 그 드라이브를 연결해야 게임을 켤 수 있어요. 게임하는 동안 드라이브를 빼면 게임이 멈추고 파일이 깨질 수 있어요.",
                    "넥슨 플러그와 게임을 끈 상태에서만 옮겨요.",
                ], id: \.self) { t in
                    HStack(alignment: .top, spacing: 6) {
                        Text("·")
                        Text(t).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 11)).foregroundStyle(Self.sub)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .task { await m.loadHomeInfo() }

        section("빠른 작업") {
            actionRow("게임 파일 검사", "런타임, 넥슨 플러그, 게임 파일이 빠지거나 바뀌지 않았는지 봐요.") { m.checkFiles() }
                .disabled(m.busy)
            actionRow("권장 설정 적용", "이 맥에 맞는 값으로 바꿔요. 바꾸기 전에 무엇이 바뀌는지 보여줘요.") { m.previewRecommend() }
            groupLine
            actionRow("Wine 명령줄 도구 열기", "터미널에서 wine cmd, wine regedit, wine winecfg를 써요.") { m.openWineTerminal() }
                .disabled(m.state != .ready)
            actionRow("게임 설치 폴더 열기") { m.openGameFolder() }
            actionRow("런처 데이터 폴더 열기") { m.openDataFolder() }
            actionRow("저장 공간 정리", "옛 런타임·엔진 꾸러미, 지난 진단, 옛 셰이더 캐시처럼 지워도 되는 것을 찾아요. 지우기 전에 보여줘요.") { m.scanCleanup() }
                .disabled(m.busy)
            actionRow("기록 폴더 열기") { m.openLogs() }
            groupLine
            actionRow(m.newVersion.map { "v\($0)으로 업데이트" } ?? "업데이트 확인",
                      m.updateCheckNote) {
                if m.newVersion != nil { m.selfUpdate() } else { m.checkNow() }
            }
            .disabled(m.updating || m.updateCheckNote == "확인하는 중…")
            if let p = m.previousVersion {
                actionRow("v\(p)으로 되돌리기", "업데이트하기 전 런처로 돌아가요. 설정과 게임은 그대로예요.") { confirmRollback = true }
                    .disabled(m.updating || m.gameRunning)
            }
            actionRow("문제 보고", "상태와 기록(개인정보는 가려요)을 모아 보여 줘요. 확인하고 고친 뒤 복사해서 보고 양식을 열어요. 올린 이슈는 누구나 볼 수 있어요.") { m.report() }
                .disabled(m.reportPreparing)
            groupLine
            actionRow("런처 지우기…", "Wine, 넥슨 플러그, 설정, 기록을 지워요. 게임은 남길 수 있어요.", destructive: true) {
                confirmUninstall = true
            }
            .disabled(m.busy || m.state == .checking)
        }
    }

    /// 옮길 폴더 고르기 (외장 SSD 등)
    func pickMoveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "여기로 옮기기"
        panel.message = "런처 데이터(Wine, 넥슨 플러그, 게임)를 옮길 폴더를 골라 주세요. APFS나 Mac OS 확장 형식의 디스크여야 해요."
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        if panel.runModal() == .OK, let url = panel.url { moveDest = url }
    }

    /// 빠른 작업 한 줄: 줄 전체가 버튼이에요.
    func actionRow(_ title: String, _ detail: String? = nil, destructive: Bool = false,
                   action: @escaping () -> Void) -> some View {
        ActionRow(title: title, detail: detail, destructive: destructive, action: action)
    }

    var groupLine: some View {
        Rectangle().fill(.black.opacity(0.07)).frame(height: 1).padding(.horizontal, 14).padding(.vertical, 4)
    }

    @ViewBuilder var gameTab: some View {
        section("실행") {
            row("게임 중 넥슨 플러그 최소화", "넥슨 플러그는 뒤에 있어도 화면을 그려서 CPU를 50~60% 써요. 최소화하면 멈춰요.",
                $m.minimizePlug) { m.save("minimize_plug", $0) }
            line
            afterGameRow
            line
            row("macOS 게임 모드", "전체 화면일 때 CPU·GPU를 게임에 먼저 줘요.",
                $m.gameMode, restart: true) { m.save("game_mode", $0) }
            line
            row("게임 모드 강제로 켜기",
                m.gameModeTool
                    ? "게임이 켜져 있는 동안 창 모드거나 다른 창이 앞에 있어도 게임 모드를 켜 둬요. 전체 화면인데도 게임 모드가 안 켜질 때 써요. 게임이 꺼지면 자동으로 되돌려요."
                    : "Xcode가 깔려 있어야 쓸 수 있어요 (App Store에서 무료). 깔고 한 번 연 뒤 런처를 다시 켜 주세요.",
                $m.gameModeForce) { m.save("game_mode_force", $0) }
                .disabled(!m.gameModeTool || !m.gameMode)
            line
            row("게임 강제 종료 ⌃⌥⌘G",
                quitHotKeyFailed
                    ? "이 키를 등록하지 못했어요 (다른 앱이 같은 키를 쓰고 있을 수 있어요). 게임이 굳으면 런처 창이나 메뉴 막대의 강제 종료를 눌러 주세요."
                    : "게임이 굳으면 이 키로 게임과 Wine만 꺼요. 런처가 켜져 있어야 해요. 키가 안 먹으면 런처 창이나 메뉴 막대의 강제 종료를 눌러 주세요. 끄기 전에 진단을 기록 폴더에 남겨요.",
                $m.quitKey) { m.save("quit_key", $0) }
            line
            row("굳은 게임 자동으로 끄기",
                "게임이 굳으면 끌지 묻는 창이 떠요. 켜 두면 60초 동안 답이 없고 여전히 굳어 있을 때 자동으로 꺼요. 끈 뒤에는 진단을 개발자에게 보낼지 물어요.",
                $m.autoQuit) { m.save("auto_quit", $0) }
        }

        section("화면") {
            // 해상도 직접 정하기는 뺐어요: 게임이 켜질 때마다 게임 안 해상도(16:9 목록 중 하나)로
            // 다시 맞춰서 런처가 넣은 값이 적용되지 않아요. 해상도는 게임 설정 → 그래픽에서 골라요.
            row("Retina 모드", m.upscaleActive
                    ? "업스케일을 켜 둬서 꺼져 있어요. 게임은 화면 크기(포인트)로 그리고 업스케일이 키워서 내보내요."
                    : "맥 화면의 원래 해상도로 그려요. 선명하지만 픽셀이 \(Int(m.screenScale * m.screenScale))배라 훨씬 무거워요. 게임 해상도는 게임 설정 → 그래픽에서 골라요.",
                Binding(get: { m.retina && !m.upscaleActive }, set: { m.retina = $0 }), restart: true) { m.save("retina", $0) }
                .disabled(m.upscaleActive)
            line
            upscaleRow
            line
            hdrRow
            line
            fpsRow
            line
            row("배터리일 때 60 FPS", "충전기를 빼고 켜면 발열과 배터리 소모를 줄여요.",
                $m.batteryFps, restart: true) { m.save("battery_fps", $0) }
            line
            row("Metal HUD", m.frameLog ? "프레임 기록을 켜 둬서 함께 보여요." : "게임 화면 위에 FPS와 GPU 정보를 보여 줘요.",
                Binding(get: { m.metalHud || m.frameLog }, set: { m.metalHud = $0 }), restart: true) { m.save("metal_hud", $0) }
                .disabled(m.frameLog)
            line
            row("프레임 기록", "게임 한 판 동안 프레임마다 걸린 시간과 GPU 시간을 남겨서 끊김과 알맞은 FPS 상한을 알려 줘요. "
                    + "기록하는 동안 Metal HUD가 보여요. 게임이 끝나면 기록 폴더에 frames로 시작하는 파일로 정리하고, 문제 보고에도 넣어요.",
                $m.frameLog, restart: true) { m.save("frame_log", $0) }
        }

        section("입력") {
            row("게임 안 한글 입력", "한국어 입력 소스로 채팅에 한글을 넣어요. 조합 중인 글자는 다음 글자를 칠 때 나타나요.",
                $m.gameHangul, restart: true) { m.save("game_hangul", $0) }
            line
            row("왼쪽 ⌘를 Ctrl로", "왼쪽 Command 키를 Ctrl 키처럼 써요.",
                $m.leftCmdCtrl, restart: true) { m.save("left_cmd_ctrl", $0) }
        }

        section("네트워크") {
            proxyRow
        }
    }

    /// 설치된 런타임 이름 (wine/.azur-runtime). 없으면 nil
    var runtimeName: String? {
        let f = m.appHome.appendingPathComponent("wine/.azur-runtime")
        return (try? String(contentsOf: f, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder var engineTab: some View {
        section("런타임") {
            VStack(alignment: .leading, spacing: 6) {
                infoLine("런타임", runtimeName.map { $0.replacingOccurrences(of: "azur-runtime-", with: "") } ?? "아직 없어요 (준비 시작을 눌러 주세요)")
                infoLine("엔진", m.engineInstalled == "default" ? "기본"
                         : m.engineInstalled == "stale" ? "예전 꾸러미 (엔진을 다시 골라 주세요)"
                         : "\(LauncherModel.engineTitle(m.engineInstalled))\(m.engineRevs[m.engineInstalled].map { " · \($0)" } ?? "")")
                infoLine("Wine", "11.0 · CrossOver 26.3 소스로 빌드")
                infoLine("그래픽", m.engineInstalled == "d3dmetal" ? "D3DMetal (Apple GPTK) · DirectX 11 → Metal"
                         : m.engineInstalled == "dxmt" ? "DXMT 개발판 · DirectX 11 → Metal" : "DXMT v0.80 · DirectX 11 → Metal")
                infoLine("CPU", "Rosetta 2 · 인텔용 게임 코드를 번역해요")
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            line
            HStack(spacing: 8) {
                PanelButton(title: "런타임 검사") { m.checkRuntime() }
                    .disabled(m.busy || m.state != .ready)
                PanelButton(title: "기록 폴더") { m.openLogs() }
            }
            .padding(12)
        }

        section("엔진 고르기") {
            engineRow
        }

        section("성능 (실험)") {
            row("AVX2 명령어 (Rosetta)", "게임 일부(Unity Burst)가 더 빠른 코드로 돌아요. 필드 64 → 67 FPS. 자주 튕기면 꺼 보세요.",
                $m.avx2, restart: true) { m.save("avx2", $0) }
            line
            row("세마포어 재사용",
                m.semReuseAutoOff
                    ? "켠 채 게임이 굳어서 런처가 자동으로 껐어요. 기록 폴더의 hang 파일을 이슈에 붙여 주시면 원인을 찾을게요. 다시 켜도 돼요."
                    : "Wine이 게임 메인 스레드의 일을 덜어 필드 FPS가 올라요(61 → 74). 켠 채 게임이 굳으면 런처가 다음 실행부터 자동으로 꺼요.",
                $m.semReuse, restart: true) { m.save("sem_reuse", $0) }
            line
            row("메모리 장부 빠르게",
                m.vprotFastAutoOff
                    ? "켠 채 게임이 굳거나 튕겨서 런처가 자동으로 껐어요. 원인이 다른 데 있었을 수도 있어요. 다시 켜도 돼요."
                    : "Wine이 게임 메모리를 잡고 놓을 때 쓰는 장부를 한꺼번에 정리해요. 실제 게임에서 메인 스레드 시간이 0.5% 줄었지만 FPS 차이는 없었어요. 켠 채 굳거나 튕기면 다음 실행부터 자동으로 꺼요.",
                $m.vprotFast, restart: true) { m.save("vprot_fast", $0) }
            line
            cpuLimitRow
        }
    }

    /// 엔진 고르기: 기본 / 저사양 / 시험 / DXMT 개발판 / D3DMetal(직접 받은 GPTK를 가져왔을 때만). 바꾸면 전에 쓰던 엔진의 파일을 지우고 새 엔진의 파일을 깔아요.
    /// 받을 파일이 있으면 엔진 받기 화면이 떠요. 저사양 맥에는 저사양 엔진을 권하기만 해요.
    var engineRow: some View {
        let recommendLite = m.engineRecommend == "lite" && m.engineChoices.contains("lite")
        return VStack(alignment: .leading, spacing: 8) {
            label("엔진", "바꾸면 전에 쓰던 엔진의 파일은 지우고 새 엔진을 깔아요. 받을 파일이 있으면 다운로드 화면이 떠요.", restart: true)
            Picker("", selection: Binding(get: { m.engine }, set: { m.pickEngine($0) })) {
                Text("기본").tag("default")
                ForEach(m.engineChoices, id: \.self) { e in
                    Text(LauncherModel.engineTitle(e) + (e == "lite" && recommendLite ? " (추천)" : "")).tag(e)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(m.busy || m.acting || m.state != .ready || m.engineChoices.isEmpty || m.running)
            if m.busy && m.progress.contains("엔진") {
                // 받을 파일 없이 바꿀 때도 10초쯤 걸려요 (런타임 압축에서 파일을 꺼내요). 그동안 하는 일을 보여 줘요.
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    engineNote(m.progress)
                }
            } else if m.engineChoices.isEmpty {
                engineNote("이 버전에는 지금 런타임에 맞는 다른 엔진이 없어요.")
            } else if m.running || m.acting {
                engineNote("게임과 넥슨 플러그를 모두 끈 뒤에 바꿀 수 있어요.")
            } else if m.engine != m.engineInstalled && !m.busy {
                engineNote("다음에 게임을 켤 때 \(LauncherModel.engineTitle(m.engine)) 엔진으로 바뀌어요.")
            }
            if m.engineInstalled == "test" && m.testAutoOff {
                HStack(spacing: 8) {
                    engineNote("시험 엔진의 실험을 켠 채 게임이 굳거나 충돌해서 다음 실행부터 껐어요. 기록 폴더의 hang·crash 파일을 이슈에 붙여 주시면 원인을 찾을게요.")
                    PanelButton(title: "다시 켜기") { m.testExperimentOn() }
                        .disabled(m.busy || m.running || m.acting)
                }
            }
            if recommendLite && m.engine != "lite" {
                Text("이 맥에는 저사양 엔진을 권해요. 고성능 코어가 4개 이하이거나 메모리가 8GB 이하인 맥이라, Wine이 쓰는 CPU를 줄이면 게임에 돌아가는 몫이 늘 수 있어요. 효과는 주로 컨트롤러를 쓸 때와 게임 창을 가려 두거나 내려 둘 때 나와요.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(hex: "#1565c0"))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(["default"] + m.engineChoices, id: \.self) { e in
                    (Text(LauncherModel.engineTitle(e) + "  ").font(.system(size: 11, weight: .semibold))
                     + Text(LauncherModel.engineAbout(e)).font(.system(size: 11)).foregroundColor(Self.sub))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 2)
            gptkRow
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    /// D3DMetal은 런처가 받아 주지 않아요. Apple 개발자 사이트에서 직접 받은 디스크 이미지를 고르면 엔진으로 만들어요.
    var gptkRow: some View {
        let have = m.engineChoices.contains("d3dmetal")
        return HStack(alignment: .top, spacing: 8) {
            engineNote(have
                ? "D3DMetal\(m.engineRevs["d3dmetal"].map { " (\($0.replacingOccurrences(of: "d3dmetal-", with: ""))" + ")" } ?? "")을 가져왔어요. 다른 버전으로 바꾸려면 디스크 이미지를 다시 골라 주세요."
                : "D3DMetal 엔진을 쓰려면 Apple 개발자 사이트에서 Evaluation environment for Windows games 디스크 이미지를 받아서 골라 주세요.")
            Spacer(minLength: 8)
            Button(have ? "다른 GPTK 고르기…" : "GPTK 고르기…") { pickGPTK() }
                .controlSize(.small)
                .disabled(m.busy || m.state != .ready || m.running)
        }
        .padding(.top, 4)
    }

    func pickGPTK() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true     // 이미 열어 둔 볼륨을 골라도 돼요
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "가져오기"
        panel.message = "Apple에서 받은 Evaluation environment for Windows games 디스크 이미지(.dmg)를 골라 주세요."
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if panel.runModal() == .OK, let url = panel.url { m.importGPTK(url) }
    }

    func engineNote(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Self.sub).fixedSize(horizontal: false, vertical: true)
    }

    /// 게임에 알릴 CPU 코어 수: 전체 / 빠른 코어 수 (터미널에서 다른 값을 넣었으면 그 값도 보여요)
    var cpuLimitRow: some View {
        let total = ProcessInfo.processInfo.processorCount, fast = LauncherModel.fastCores
        return VStack(alignment: .leading, spacing: 8) {
            label("게임에 알릴 CPU 코어 수",
                  "게임은 코어 수만큼 작업 스레드를 만들어요(이 맥은 \(total)개). 빠른 코어가 적은 맥에서는 줄이면 덜 끊길 수 있는데, 지금 런타임은 줄였을 때 게임이 받는 CPU 번호가 알려 준 코어 수를 넘어서 게임이 꺼질 수 있어요(Mac mini M4에서 4개로 줄였을 때 제보). 꺼지면 전체로 되돌려 주세요.",
                  restart: true)
            Picker("", selection: Binding(get: { m.cpuLimit }, set: { m.cpuLimit = $0; m.save("cpu_limit", String($0)) })) {
                Text("전체 \(total)개").tag(0)
                if fast >= 2 && fast < total { Text("빠른 코어 수 \(fast)개").tag(fast) }
                if m.cpuLimit != 0 && m.cpuLimit != fast { Text("\(m.cpuLimit)개").tag(m.cpuLimit) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    func infoLine(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(key).font(.system(size: 12)).foregroundStyle(Self.sub).frame(width: 52, alignment: .leading)
            Text(value).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder var licenseTab: some View {
        section("이 런처") {
            licenseRow("아주르 프로밀리아 런처", "MIT · © 2026 azur-promilia-launcher contributors",
                       "https://github.com/SELCORE/azur-promilia-launcher/blob/main/LICENSE")
        }

        section("런타임에 들어 있는 것") {
            licenseRow("Wine (CrossOver 26.3 소스)", "LGPL 2.1+ · CodeWeavers와 Wine 기여자. 이 저장소의 패치를 넣어 빌드",
                       "https://media.codeweavers.com/pub/crossover/source/")
            line
            licenseRow("DXMT v0.80", "LGPL 2.1+ · Feifan He (3Shain). GPU 멈춤 수정과 HDR 패치를 넣어 빌드",
                       "https://github.com/3Shain/dxmt/tree/v0.80")
            line
            licenseRow("GMP 6.3, Nettle 3.10, GnuTLS 3.8", "LGPL · 공식 소스 릴리스에서 빌드", "https://www.gnutls.org")
            line
            licenseRow("FreeType 2.13", "FTL · 글꼴 그리기", "https://freetype.org")
            line
            HStack(spacing: 8) {
                PanelButton(title: "SOURCES.txt 열기") {
                    NSWorkspace.shared.open(m.appHome.appendingPathComponent("wine/SOURCES.txt"))
                }
                .disabled(runtimeName == nil)
                PanelButton(title: "패치 보기") {
                    if let u = URL(string: "https://github.com/SELCORE/azur-promilia-launcher/tree/main/runtime/patches") { NSWorkspace.shared.open(u) }
                }
            }
            .padding(12)
        }

        section("준비할 때 받는 것 (런처에 들어 있지 않아요)") {
            licenseRow("Wine Mono 10.4.1", "MIT 등 · Wine 프로젝트 공식 릴리스에서 받아요",
                       "https://github.com/wine-mono/wine-mono")
            line
            licenseRow("Microsoft Edge WebView2", "Microsoft · 넥슨 플러그 화면용. Microsoft 공식 설치 프로그램으로 설치해요",
                       "https://developer.microsoft.com/microsoft-edge/webview2/")
            line
            licenseRow("넥슨 플러그, 아주르 프로밀리아", "넥슨·Manjuu · 각 권리자의 저작물이자 상표. 넥슨 공식 서버에서 받아요", nil)
            line
            licenseRow("게임 안 한글 글꼴", "Apple · 맥의 AppleGothic을 이 맥의 Wine 글꼴 폴더에만 복사해 써요", nil)
        }
    }

    func licenseRow(_ name: String, _ detail: String, _ url: String?) -> some View {
        // detail: "라이선스 · 설명" 이면 라이선스를 이름 옆 꼬리표로 보여 줘요
        let parts = detail.components(separatedBy: " · ")
        let tag = parts.count > 1 ? parts[0] : nil
        let rest = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : detail
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 13, weight: .medium))
                    if let tag {
                        Text(tag)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Self.accent)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Self.accent.opacity(0.1), in: Capsule())
                            .fixedSize()
                    }
                }
                Text(rest).font(.system(size: 11)).foregroundStyle(Self.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let url, let u = URL(string: url) {
                PanelButton(title: "출처", compact: true) { NSWorkspace.shared.open(u) }
                    .fixedSize()
                    .help("출처 열기")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    /// 흰 단색 바탕
    var background: some View { Color.white }

    var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("설정").font(.system(size: 19, weight: .bold))
                Text("\u{201C}다시 켜야 적용\u{201D}은 넥슨 플러그를 다시 켜면 바뀌어요")
                    .font(.system(size: 11))
                    .foregroundStyle(Self.sub)
            }
            Spacer()
            Button(action: close) {
                Text("닫기")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(.black.opacity(0.06), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .keyboardShortcut(.cancelAction)
            .help("닫기 (esc)")
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Self.accent)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 0) { content() }
                .background(Color(hex: "#f3f5f8"), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.06)))
        }
    }

    var line: some View {
        Rectangle().fill(.black.opacity(0.07)).frame(height: 1).padding(.leading, 14)
    }

    func label(_ title: String, _ detail: String?, restart: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 13, weight: .medium))
                if restart {
                    Text("다시 켜야 적용")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Self.sub)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.black.opacity(0.05), in: Capsule())
                        .help("넥슨 플러그를 다시 켜야 적용돼요")
                }
            }
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Self.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func toggle(_ value: Binding<Bool>, onChange: @escaping (Bool) -> Void) -> some View {
        Toggle("", isOn: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; onChange($0) }))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
    }

    func row(_ title: String, _ detail: String?, _ value: Binding<Bool>, restart: Bool = false,
             onChange: @escaping (Bool) -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            label(title, detail, restart: restart)
            Spacer(minLength: 8)
            toggle(value, onChange: onChange)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    var afterGameRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("게임이 끝나면", "Wine 끄기는 넥슨 플러그까지 닫아 배터리를 아껴요.", restart: false)
            Picker("", selection: Binding(get: { m.afterGame }, set: { m.afterGame = $0; m.save("after_game", $0) })) {
                Text("넥슨 플러그 띄우기").tag("restore")
                Text("Wine 끄기").tag("quit")
                Text("그대로").tag("none")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    /// 이 맥 화면이 HDR(EDR)을 낼 수 있는지 (XDR 디스플레이, HDR 외장 모니터)
    var screenSupportsHDR: Bool {
        (NSScreen.screens.map { $0.maximumPotentialExtendedDynamicRangeColorComponentValue }.max() ?? 1) > 1
    }

    var hdrRow: some View {
        let ok = screenSupportsHDR
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                label("HDR (베타)",
                      ok ? "게임에는 HDR 메뉴가 없어서, 화면을 내보낼 때 맥 HDR 화면에 맞게 밝은 부분(햇빛, 빛 효과)은 더 밝게, 색은 더 넓게 넓혀요. 맥 화면 밝기를 낮출수록 효과가 커져요. 베타라 장면에 따라 색이 원래와 다르게 보일 수 있어요."
                         : "이 맥 화면은 HDR을 낼 수 없어요. XDR 디스플레이나 HDR 모니터에서 켤 수 있어요.",
                      restart: true)
                Spacer(minLength: 8)
                toggle($m.hdr) { m.save("hdr", $0) }
                    .disabled(!ok && !m.hdr)
            }
            if m.hdr {
                Picker("", selection: Binding(get: { m.hdrPeak }, set: { m.hdrPeak = $0; m.save("hdr_peak", $0) })) {
                    Text("은은하게").tag("2")
                    Text("보통").tag("4")
                    Text("강하게").tag("8")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    var upscaleRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("업스케일 (MetalFX, 베타)",
                  "게임 창 크기에 고른 배수를 곱한 크기로 또렷하게 키워서 내보내요. Retina 화면에서는 2배가 화면의 원래 해상도와 맞아요. 게임 안 해상도 설정과는 따로예요: 게임이 그리는 양은 그대로고, 키우는 일만큼 GPU를 더 써요 (2배가 1.5배보다 더 써요).",
                  restart: true)
            Picker("", selection: Binding(get: { m.upscale }, set: { m.upscale = $0; m.save("upscale", $0) })) {
                Text("끔").tag("0")
                Text("1.5배").tag("1.5")
                Text("2배").tag("2")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if m.screenScale < 2 {
                // 1배 화면은 창 크기가 곧 화면 픽셀이라, 켜면 화면보다 크게(4K면 8K) 그렸다가 줄이기만 해요.
                Text(m.upscale != "0"
                     ? "지금 주 화면은 배율이 1배(일반 모니터)라, 켜 둬도 쓰지 않아요. 이런 화면에서는 화면보다 크게 그렸다가 다시 줄이느라 느려지기만 해요. 쓰려면 시스템 설정 → 디스플레이에서 글자가 크게 보이는 해상도(4K 모니터면 1920×1080)를 고르세요."
                     : "지금 주 화면은 배율이 1배(일반 모니터)라 켜도 쓰지 않아요. Retina 화면이나, 글자가 크게 보이는 해상도(4K 모니터의 1920×1080 등)로 맞춘 모니터에서 써요.")
                    .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        // 모니터를 바꾸거나 해상도를 바꾸면 위 안내를 다시 그려요
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            m.objectWillChange.send()
        }
    }

    var fpsRow: some View {
        HStack(alignment: .center, spacing: 12) {
            label("모니터 주사율 직접 정하기", fpsHint, restart: true)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                numberField("fps", "Hz", $m.fps)
                Text("Hz").font(.system(size: 11)).foregroundStyle(Self.sub)
            }
            .disabled(!m.customFps)
            .opacity(m.customFps ? 1 : 0.45)
            toggle($m.customFps) { m.save("custom_fps", $0) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    /// HTTP 프록시: 켜기 스위치 아래에 주소 칸. 게임이 켜질 때의 Wine 환경에만 들어가고 런처 앱 자체는 거치지 않아요.
    var proxyRow: some View {
        let empty = m.httpProxyHost.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                label("HTTP 프록시",
                      "게임의 통신을 이 프록시로 보내요. 런처 자체(소식, 업데이트, 런타임 받기)에는 쓰지 않아요. 넥슨 플러그와 NGM도 같은 Wine 환경을 받아서 일부 통신은 함께 거칠 수 있어요.",
                      restart: true)
                Spacer(minLength: 8)
                toggle($m.httpProxy) { m.save("http_proxy", $0) }
            }
            TextField("127.0.0.1:8080", text: Binding(get: { m.httpProxyHost },
                                                       set: { m.httpProxyHost = $0; edited.insert("http_proxy_host") }))
                .textFieldStyle(.plain)
                .font(.system(size: 12).monospacedDigit())
                .autocorrectionDisabled()
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.15)))
                .onSubmit { commitProxyHost() }
            if m.httpProxy && empty {
                Text("프록시 주소(호스트:포트)를 넣어야 써요.")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    func commitProxyHost() {
        edited.remove("http_proxy_host")
        let v = m.httpProxyHost.trimmingCharacters(in: .whitespaces)
        m.httpProxyHost = v
        m.save("http_proxy_host", v)
    }

    /// 이 화면의 주사율과, 낮게 묶을 때 고르게 보이는 값(주사율을 나누어떨어뜨리는 값)을 알려 줘요.
    var fpsHint: String {
        let hz = AppDelegate.displayHz
        guard hz >= 30 else { return "FPS가 60 아래로 묶이면 켜고 모니터 주사율(예: 120)을 넣으세요." }
        let even = [hz, hz / 2, hz / 3, hz / 4].filter { $0 >= 30 }.map(String.init).joined(separator: ", ")
        return "FPS가 60 아래로 묶이면 켜고 모니터 주사율을 넣으세요. 이 화면은 \(hz)Hz예요. 더 낮게 묶을 때는 \(even)처럼 주사율을 나누어떨어뜨리는 값이 고르게 보여요."
    }

    func numberField(_ key: String, _ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = $0; edited.insert(key) }))
            .textFieldStyle(.plain)
            .font(.system(size: 12).monospacedDigit())
            .multilineTextAlignment(.center)
            .frame(width: 58)
            .padding(.vertical, 5)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.15)))
            .onSubmit { commit(key, text.wrappedValue) }
    }

    func commit(_ key: String, _ value: String) {
        edited.remove(key)
        m.save(key, value.filter(\.isNumber))
    }

    func commitNumbers() {
        for key in edited.sorted() {
            if key == "fps" { commit(key, m.fps) }
            if key == "http_proxy_host" { commitProxyHost() }
        }
    }
}

/// 설정 패널의 작은 버튼 (흰 바탕용)
/// 빠른 작업 줄: 마우스를 올리면 옅게 칠해지고, 지우기 같은 위험한 작업은 빨간 글씨예요.
struct ActionRow: View {
    let title: String
    let detail: String?
    var destructive = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(destructive ? Color(hex: "#c4362b") : SettingsPanel.accent)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsPanel.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(hover && enabled ? Color.black.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
        .padding(.horizontal, 4).padding(.vertical, 1)
    }
}

struct PanelButton: View {
    let title: String
    var destructive = false
    var compact = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: compact ? 11 : 12, weight: .medium)).lineLimit(1)
            .padding(.horizontal, compact ? 9 : 10)
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(height: compact ? 26 : 32)
            .foregroundStyle(destructive ? Color(hex: "#d93a2b") : Color(hex: "#1b2230"))
            .background((destructive ? Color(hex: "#d93a2b") : .black).opacity(hover && enabled ? 0.1 : 0.05),
                        in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.black.opacity(0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
    }
}

extension Color {
    /// "#21639a" 같은 16진수 색
    init(hex: String) {
        let h = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        let v = UInt32(h, radix: 16) ?? 0x21639a
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

// MARK: - 메뉴 막대

struct MenuBarContent: View {
    @EnvironmentObject var m: LauncherModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(m.statusLine)
        if let t = m.playTimeLine { Text("플레이 시간 · \(t)") }
        Divider()
        Button("게임 바로 시작") { m.play() }
            .disabled(m.acting || m.gameRunning || m.state != .ready || m.startBlockedReason != nil)
        Button(m.plugRunning ? "넥슨 플러그 앞으로" : "넥슨 플러그만 실행") {
            m.showPlug()
        }
        .disabled(m.acting || m.state != .ready || (!m.plugRunning && m.startBlockedReason != nil))
        Button("스크린샷 (⌘⇧9)") { m.takeScreenshot() }
            .disabled(!m.gameRunning)
        Button("게임 강제 종료 (⌃⌥⌘G)") { m.forceQuitGame() }
            .disabled(!m.gameRunning)
        Button("모두 종료") { m.stop() }
            .disabled(m.acting || !(m.running || m.stale))
        Divider()
        Button("런처 창 열기") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("스크린샷 폴더 열기") { m.openScreenshots() }
        Button("런처 끝내기") { NSApp.terminate(nil) }
    }
}

// MARK: 움직이는 배경 (공식 사이트 첫 화면 영상)

/// 소리 없이 반복 재생해요. 게임 중이거나 창이 가려져 있으면 멈춰서 CPU·GPU를 쓰지 않아요.
struct LoopingVideo: NSViewRepresentable {
    let url: URL
    let playing: Bool

    final class PlayerView: NSView {
        let player = AVQueuePlayer()
        var looper: AVPlayerLooper?
        var url: URL?
        var wantPlay = false
        private var obs: NSObjectProtocol?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            let l = AVPlayerLayer(player: player)
            l.videoGravity = .resizeAspectFill
            layer = l
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
        }
        required init?(coder: NSCoder) { fatalError() }

        func load(_ u: URL) {
            guard u != url else { return }
            url = u
            player.removeAllItems()
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: u))
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let o = obs { NotificationCenter.default.removeObserver(o); obs = nil }
            guard let w = window else { player.pause(); return }
            obs = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                         object: w, queue: .main) { [weak self] _ in self?.apply() }
            apply()
        }

        /// 창이 화면에 보이고 재생해야 할 때만 틀어요.
        func apply() {
            let visible = window?.occlusionState.contains(.visible) ?? false
            if wantPlay && visible { player.play() } else { player.pause() }
        }
        deinit { if let o = obs { NotificationCenter.default.removeObserver(o) } }
    }

    func makeNSView(context: Context) -> PlayerView { PlayerView(frame: .zero) }
    func updateNSView(_ v: PlayerView, context: Context) {
        v.load(url)
        v.wantPlay = playing
        v.apply()
    }
    static func dismantleNSView(_ v: PlayerView, coordinator: ()) { v.player.pause() }
}
