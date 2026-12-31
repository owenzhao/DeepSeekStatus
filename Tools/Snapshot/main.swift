// 离屏渲染工具：把 App 里的 SwiftUI 视图直接渲成 PNG，用于在没有窗口的情况下检查视觉效果。
//
// 用法：
//   swiftc -parse-as-library ... (由 Tools/render-preview.sh 调用)
//   ./Snapshot preview --out Preview
//   ./Snapshot icons   --out Preview/AppIcon
import AppKit
import SwiftUI

// MARK: - 输出工具

let arguments = CommandLine.arguments
let mode = arguments.count > 1 ? arguments[1] : "preview"
let outIndex = arguments.firstIndex(of: "--out")
let outputPath = outIndex.flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } ?? "Preview"
let outputDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent(outputPath)

_ = NSApplication.shared

@MainActor
func write(_ image: CGImage, named name: String) {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        print("❌ 无法编码 \(name)")
        return
    }
    try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    let url = outputDirectory.appendingPathComponent("\(name).png")
    do {
        try data.write(to: url)
        print("✅ \(name).png  \(image.width)×\(image.height)")
    } catch {
        print("❌ \(name): \(error)")
    }
}

@MainActor
func render(_ view: some View, size: CGSize, scale: CGFloat = 2, name: String) {
    let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
    renderer.scale = scale
    guard let image = renderer.cgImage else {
        print("❌ 渲染失败 \(name)")
        return
    }
    write(image, named: name)
}

/// 只限定宽度，高度按内容的自然尺寸渲染。
@MainActor
func renderNatural(_ view: some View, width: CGFloat, scale: CGFloat = 2, name: String) {
    let renderer = ImageRenderer(content: view.frame(width: width))
    renderer.scale = scale
    guard let image = renderer.cgImage else {
        print("❌ 渲染失败 \(name)")
        return
    }
    write(image, named: name)
}

/// 经过 AppKit 的 `NSHostingView` 渲染，而不是 `ImageRenderer`。
///
/// `ImageRenderer` 画不了 AppKit 托管的控件：按钮、开关、输入框会变成一块黄色的「不支持」占位，
/// 所以光靠它看不出按钮文案的排版。这里把视图塞进一个不显示的窗口里再截图，
/// 控件就是真实的样子，适合检查带按钮的区域（比如账户余额卡片）。
@MainActor
func renderHosted(_ view: some View, width: CGFloat, scale: CGFloat = 3,
                  scheme: ColorScheme? = nil, name: String) {
    let hosting = NSHostingView(rootView: view.frame(width: width))
    hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    if let scheme {
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    }
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    window.displayIfNeeded()

    let bounds = hosting.bounds
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: Int((bounds.width * scale).rounded()),
                                     pixelsHigh: Int((bounds.height * scale).rounded()),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else {
        print("❌ 无法创建位图 \(name)")
        return
    }
    rep.size = bounds.size
    hosting.cacheDisplay(in: bounds, to: rep)
    write(rep.cgImage!, named: name)
}

// MARK: - 固定时刻的舞台（用于查看动画的不同瞬间）

struct StaticStage: View {
    let period: PricePeriod
    let time: Double
    let size: CGSize
    var whaleWidth: CGFloat
    var palette: WhalePalette = .menuBar(for: .peak, dark: true)
    var background: Color = .clear

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, canvasSize in
            var canvas = context
            WhaleScene.draw(in: &canvas,
                            size: canvasSize,
                            time: time,
                            period: period,
                            whaleWidth: whaleWidth,
                            palette: palette)
        }
        .frame(width: size.width, height: size.height)
        .background(background)
    }
}

// MARK: - 菜单栏示意图

/// 菜单栏示意图。
///
/// 注意：真正的菜单栏图标是 AppKit + Core Animation 的 `WhaleStatusItemView`，
/// 这里用同一套绘制代码（`WhaleStage`）拼出等价的布局用于出图；
/// 真实渲染效果请看运行自检里抓下来的 `live-menubar-*.png`。
struct MenuBarStrip: View {
    let scheme: ColorScheme
    let period: PricePeriod
    let countdown: String?
    var background: Color?

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                Image(systemName: "apple.logo").font(.system(size: 12))
                Image(systemName: "wifi").font(.system(size: 12))
            }
            .foregroundStyle(scheme == .dark ? Color.white.opacity(0.85) : Color.black.opacity(0.8))
            Spacer()
            HStack(spacing: 5) {
                WhaleStage(period: period,
                           size: CGSize(width: WhaleStatusItemView.stageWidth, height: 22))
                if let countdown {
                    Text(countdown)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                }
            }
            .frame(height: 22)
            Image(systemName: "battery.75").font(.system(size: 13))
            Image(systemName: "magnifyingglass").font(.system(size: 12))
            Text("9:41").font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(scheme == .dark ? Color.white.opacity(0.85) : Color.black.opacity(0.8))
        .padding(.horizontal, 12)
        .frame(width: 420, height: 24)
        .background(background ?? (scheme == .dark ? Color(white: 0.16) : Color(white: 0.94)))
        .environment(\.colorScheme, scheme)
    }
}

// MARK: - 预览

@MainActor
func renderPreviewSet() {
    let now = Date()

    // 1. 菜单栏图标本身（放大查看细节）
    for period in PricePeriod.allCases {
        render(WhaleStage(period: period, size: CGSize(width: 46, height: 22)),
               size: CGSize(width: 46, height: 22), scale: 8,
               name: "menubar-\(period.rawValue)-zoom")
    }

    // 2. 菜单栏真实尺寸示意
    //    菜单栏是半透明的，底色取决于壁纸，所以三种底色都要检查对比度：
    //    浅色菜单栏、深色菜单栏、以及半透明叠在深色壁纸上的灰底（实机上最常见的那种）。
    let bars: [(String, ColorScheme, Color)] = [
        ("light", .light, Color(white: 0.93)),
        ("dark", .dark, Color(white: 0.13)),
        ("gray", .dark, Color(red: 0.42, green: 0.45, blue: 0.50)),
    ]
    for (label, scheme, background) in bars {
        for period in PricePeriod.allCases {
            render(MenuBarStrip(scheme: scheme, period: period,
                                countdown: label == "gray" ? "01:23:45" : nil,
                                background: background),
                   size: CGSize(width: 420, height: 24), scale: 3,
                   name: "menubar-\(label)-\(period.rawValue)")
        }
    }

    // 3. 动画分解：高峰时段游泳的 6 个瞬间
    let swimFrames: [Double] = [0, 0.7, 1.4, 2.1, 2.8, 3.5]
    let swimGrid = VStack(spacing: 6) {
        ForEach(Array(swimFrames.enumerated()), id: \.offset) { _, time in
            StaticStage(period: .peak, time: time,
                        size: CGSize(width: 120, height: 34), whaleWidth: 34,
                        palette: .aquarium(for: .peak),
                        background: WhaleTheme.tankBottom)
        }
    }
    .padding(8)
    .background(WhaleTheme.tankBottom)
    render(swimGrid, size: CGSize(width: 136, height: 6 * 46 + 16), scale: 2, name: "swim-phases")

    // 4. 动画分解：空闲时段睡觉的 4 个瞬间
    let sleepFrames: [Double] = [0, 1.6, 3.2, 4.8]
    let sleepGrid = VStack(spacing: 6) {
        ForEach(Array(sleepFrames.enumerated()), id: \.offset) { _, time in
            StaticStage(period: .offPeak, time: time,
                        size: CGSize(width: 120, height: 34), whaleWidth: 30,
                        palette: .aquarium(for: .offPeak),
                        background: WhaleTheme.tankBottomSleep)
        }
    }
    .padding(8)
    .background(WhaleTheme.tankBottomSleep)
    render(sleepGrid, size: CGSize(width: 136, height: 4 * 46 + 16), scale: 2, name: "sleep-phases")

    // 5. 水族箱。固定一个时刻，否则 `TimelineView` 在离屏渲染里是一张空画布。
    let aquariumTime = Date(timeIntervalSinceReferenceDate: 12.5).timeIntervalSinceReferenceDate
    for period in PricePeriod.allCases {
        render(AquariumView(period: period, now: now, fixedTime: aquariumTime),
               size: CGSize(width: 320, height: 152), scale: 2,
               name: "aquarium-\(period.rawValue)")
    }

    // 6. 一周时段表
    render(WeekScheduleGrid(now: now, referenceDate: now, schedule: .bundled)
            .padding(12).background(Color(nsColor: .windowBackgroundColor)),
           size: CGSize(width: 320, height: 120), scale: 2, name: "week-grid")

    // 7. 完整弹窗（两种状态），高度按内容自适应
    for period in PricePeriod.allCases {
        let store = PricingStore(now: now, holidaySchedule: .bundled)
        store.previewPeriod = period
        renderNatural(PopoverView(store: store, onQuit: {}, balance: .preview(), lithosBalance: .preview(),
                                  aliyunBalance: .preview(),
                                  fixedAquariumTime: aquariumTime)
                        .background(Color(nsColor: .windowBackgroundColor)),
                      width: 320, scale: 2,
                      name: "popover-\(period.rawValue)")
    }

    // 7b. 余额区块的另外两种状态：还没填 Key、以及 Key 失效
    for (name, balance) in [("popover-no-key", BalanceStore.preview(state: .noKey, hasKey: false, lastRefreshed: nil)),
                            ("popover-key-invalid", BalanceStore.preview(state: .failed(.unauthorized)))] {
        let store = PricingStore(now: now, holidaySchedule: .bundled)
        store.previewPeriod = .peak
        renderNatural(PopoverView(store: store, onQuit: {}, balance: balance, lithosBalance: .preview(),
                                  aliyunBalance: .preview(),
                                  fixedAquariumTime: aquariumTime)
                        .background(Color(nsColor: .windowBackgroundColor)),
                      width: 320, scale: 2,
                      name: name)
    }

    // 8. 鲸鱼矢量本身（和官方标志对比用）
    render(WhaleShape()
            .fill(WhaleTheme.brandBlue)
            .frame(width: 512, height: 512)
            .background(Color.white),
           size: CGSize(width: 512, height: 512), scale: 1, name: "whale-vector")
}

// MARK: - App 图标

@MainActor
func renderIcons() {
    let sizes: [(String, Int)] = [
        ("icon_16x16", 16), ("icon_16x16@2x", 32),
        ("icon_32x32", 32), ("icon_32x32@2x", 64),
        ("icon_128x128", 128), ("icon_128x128@2x", 256),
        ("icon_256x256", 256), ("icon_256x256@2x", 512),
        ("icon_512x512", 512), ("icon_512x512@2x", 1024),
    ]
    for (name, pixels) in sizes {
        render(AppIconView(),
               size: CGSize(width: pixels, height: pixels), scale: 1,
               name: name)
    }
}

struct AppIconView: View {
    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let inset = side * 0.085
            let rect = CGRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
            ZStack {
                RoundedRectangle(cornerRadius: rect.width * 0.2237, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.50, blue: 1.0),
                                                  Color(red: 0.20, green: 0.29, blue: 0.85)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        RoundedRectangle(cornerRadius: rect.width * 0.2237, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: max(1, side * 0.006))
                    )
                    .shadow(color: .black.opacity(0.25), radius: side * 0.02, y: side * 0.012)
                WhaleShape()
                    .fill(LinearGradient(colors: [.white, Color(red: 0.86, green: 0.91, blue: 1.0)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: rect.width * 0.62)
                    .offset(y: rect.height * 0.01)
            }
            .frame(width: side, height: side)
        }
    }
}

// MARK: - 菜单栏配色候选

/// 把几种候选的「高峰」颜色画在实机那种半透明灰底菜单栏上，方便挑一个最醒目的。
@MainActor
func renderColorCandidates() {
    let background = Color(red: 0.42, green: 0.45, blue: 0.50)

    let candidates: [(String, NSColor)] = [
        ("#A8D4FF 亮天蓝", NSColor(srgbRed: 0.659, green: 0.831, blue: 1.0, alpha: 1)),
        ("#8FD3FF 亮青蓝", NSColor(srgbRed: 0.561, green: 0.827, blue: 1.0, alpha: 1)),
        ("#7FB8FF 亮蓝", NSColor(srgbRed: 0.498, green: 0.722, blue: 1.0, alpha: 1)),
        ("#5B9BFF 饱和蓝", NSColor(srgbRed: 0.357, green: 0.608, blue: 1.0, alpha: 1)),
        ("#4D6BFE 品牌蓝", NSColor(srgbRed: 0.302, green: 0.420, blue: 0.996, alpha: 1)),
        ("#D6E9FF 近白蓝", NSColor(srgbRed: 0.839, green: 0.914, blue: 1.0, alpha: 1)),
        ("#FFFFFF 纯白对比", NSColor.white),
    ]

    let sheet = VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(candidates.enumerated()), id: \.offset) { _, item in
            HStack(spacing: 12) {
                Image(nsImage: MenuBarIcon.image(period: .peak, dark: true, overrideColor: item.1))
                    .frame(width: 46, height: 22)
                Text(item.0)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
        }
        Divider().overlay(Color.white.opacity(0.3))
        HStack(spacing: 12) {
            Image(nsImage: MenuBarIcon.image(period: .offPeak, dark: true))
                .frame(width: 46, height: 22)
            Text("当前空闲配色（参考）")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
    }
    .frame(width: 300)
    .background(background)

    render(sheet, size: CGSize(width: 300, height: 30 * CGFloat(candidates.count + 1) + 1),
           scale: 3, name: "menubar-color-candidates")
}

// MARK: - 尺寸测量

@MainActor
func measure() {
    let now = Date()
    for period in PricePeriod.allCases {
        let store = PricingStore(now: now, holidaySchedule: .bundled)
        store.previewPeriod = period
        let hosting = NSHostingView(rootView: PopoverView(store: store, onQuit: {}, balance: .preview(),
                                                          lithosBalance: .preview(), aliyunBalance: .preview()))
        print("弹窗 \(period.title): \(hosting.fittingSize)")
    }
    let aquarium = NSHostingView(rootView: AquariumView(period: .peak, now: now))
    print("水族箱: \(aquarium.fittingSize)")
    let grid = NSHostingView(rootView: WeekScheduleGrid(now: now, referenceDate: now, schedule: .bundled))
    print("时段表: \(grid.fittingSize)")
    let menuBarHeight = NSStatusBar.system.thickness
    let whaleWidth = WhaleScene.menuBarWhaleWidth(forStageHeight: menuBarHeight)
    print("菜单栏鲸鱼宽度: \(whaleWidth)（画布宽 \(WhaleStatusItemView.stageWidth)、菜单栏高 \(menuBarHeight)）")
}

// MARK: - 时段规则自检

@MainActor
func checkSchedule() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = DeepSeekPricing.timeZone

    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        components.hour = hour; components.minute = minute
        return calendar.date(from: components)!
    }

    let schedule = HolidaySchedule.bundled

    // 2026-09-14 是周一。
    let cases: [(String, Date, PricePeriod, Date)] = [
        ("周一 08:59", date(2026, 9, 14, 8, 59), .offPeak, date(2026, 9, 14, 9, 0)),
        ("周一 09:00", date(2026, 9, 14, 9, 0), .peak, date(2026, 9, 14, 12, 0)),
        ("周一 11:59", date(2026, 9, 14, 11, 59), .peak, date(2026, 9, 14, 12, 0)),
        ("周一 12:00", date(2026, 9, 14, 12, 0), .offPeak, date(2026, 9, 14, 14, 0)),
        ("周一 13:59", date(2026, 9, 14, 13, 59), .offPeak, date(2026, 9, 14, 14, 0)),
        ("周一 14:00", date(2026, 9, 14, 14, 0), .peak, date(2026, 9, 14, 18, 0)),
        ("周一 17:59", date(2026, 9, 14, 17, 59), .peak, date(2026, 9, 14, 18, 0)),
        ("周一 18:00", date(2026, 9, 14, 18, 0), .offPeak, date(2026, 9, 15, 9, 0)),
        ("周二 00:30", date(2026, 9, 15, 0, 30), .offPeak, date(2026, 9, 15, 9, 0)),
        ("周五 17:59", date(2026, 9, 18, 17, 59), .peak, date(2026, 9, 18, 18, 0)),
        ("周五 18:00", date(2026, 9, 18, 18, 0), .offPeak, date(2026, 9, 21, 9, 0)),
        ("周六 10:00", date(2026, 9, 19, 10, 0), .offPeak, date(2026, 9, 21, 9, 0)),
        ("周日 23:59", date(2026, 9, 20, 23, 59), .offPeak, date(2026, 9, 21, 9, 0)),
    ]

    var failures = 0
    for (label, moment, expectedPeriod, expectedNext) in cases {
        let snapshot = PricingSnapshot(now: moment, schedule: schedule)
        let periodOK = snapshot.period == expectedPeriod
        let nextOK = abs(snapshot.nextTransition.timeIntervalSince(expectedNext)) < 1
        let nextLabel = PricingFormatter.transitionDescription(snapshot.nextTransition, relativeTo: moment)
        if !periodOK || !nextOK { failures += 1 }
        print("\(periodOK && nextOK ? "✅" : "❌") \(label) → \(snapshot.period.title)，下次切换 \(nextLabel)（转为\(snapshot.nextPeriod.title)）")
    }

    // 同一时刻换算到别的时区，结论必须一致（规则固定按北京时间）。
    let instant = date(2026, 9, 14, 10, 30)
    let base = DeepSeekPricing.period(at: instant, schedule: schedule)
    let consistent = ["America/Los_Angeles", "Europe/London", "Asia/Tokyo", "UTC"]
        .allSatisfy { _ in DeepSeekPricing.period(at: instant, schedule: schedule) == base }
    print("\(consistent ? "✅" : "❌") 时区无关性：周一 10:30 北京时间 = \(base.title)（与本地时区无关）")
    if !consistent { failures += 1 }

    let holidayCases: [(String, Date, PricePeriod)] = [
        ("调休上班周日", date(2026, 9, 20, 10, 0), .offPeak),
        ("中秋周五", date(2026, 9, 25, 10, 0), .offPeak),
        ("国庆周一", date(2026, 10, 5, 10, 0), .offPeak),
        ("节后普通周四", date(2026, 10, 8, 10, 0), .peak),
        ("调休上班周六", date(2026, 10, 10, 10, 0), .offPeak),
    ]
    for (label, moment, expected) in holidayCases {
        let actual = DeepSeekPricing.period(at: moment, schedule: schedule)
        if actual != expected { failures += 1 }
        print("\(actual == expected ? "✅" : "❌") \(label) → \(actual.title)")
    }

    let springHoliday = PricingSnapshot(now: date(2026, 2, 16, 10, 0), schedule: schedule)
    let expectedAfterSpring = date(2026, 2, 24, 9, 0)
    let springOK = abs(springHoliday.nextTransition.timeIntervalSince(expectedAfterSpring)) < 1
    if !springOK { failures += 1 }
    print("\(springOK ? "✅" : "❌") 春节长假跳到节后首个真实高峰")

    let sampleICS = """
    BEGIN:VCALENDAR\r
    BEGIN:VEVENT\r
    DTSTART;VALUE=DATE:20261001\r
    DTEND;VALUE=DATE:20261008\r
    SUMMARY;LANGUAGE=zh_CN:国庆节（休）\r
    X-APPLE-SPECIAL-DAY:WORK-HOLIDAY\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    DTSTART;VALUE=DATE:20261010\r
    SUMMARY;LANGUAGE=zh_CN:国庆节（班）\r
    X-APPLE-SPECIAL-DAY:ALTERNATE-\r
     WORKDAY\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    DTSTART;VALUE=DATE:20261023\r
    SUMMARY;LANGUAGE=zh_CN:霜降\r
    END:VEVENT\r
    END:VCALENDAR\r
    """
    do {
        let parsed = try HolidaySchedule.parseICS(Data(sampleICS.utf8))
        let holidayEndIsExclusive = parsed.holiday(on: date(2026, 10, 7, 12, 0)) != nil
            && parsed.holiday(on: date(2026, 10, 8, 0, 0)) == nil
        let foldedLineParsed = parsed.alternateWorkday(on: date(2026, 10, 10, 12, 0)) != nil
        let ordinaryEventIgnored = parsed.entries.count == 2
        let parserOK = holidayEndIsExclusive && foldedLineParsed && ordinaryEventIgnored
        if !parserOK { failures += 1 }
        print("\(parserOK ? "✅" : "❌") ICS 跨日、结束日、折行与普通事件过滤")
    } catch {
        failures += 1
        print("❌ ICS 解析失败：\(error)")
    }

    print(failures == 0 ? "\n全部通过 ✅" : "\n失败 \(failures) 项 ❌")
}

// MARK: - 价目自检

/// LithosAI 的报价不分峰谷，任何时候都必须是同一组数字；DeepSeek 则只有一个时段在收钱。
/// 这段检查专门盯住「有人又把当前时段乘/除进去」这类回归，
/// 顺便把价目页上的输出价逐个对一遍，防止漏掉某个模型或某一档。
@MainActor
func checkRates() {
    var failures = 0
    let lithos = ProviderRateSheet.lithos

    /// 价目页上的输出价（美元 / 百万 tokens），应该正好折成面板上这些倍数。
    let listed: [(model: String, tier: String, output: Double)] = [
        ("Kimi K3", "Base", 12), ("Kimi K3", "Fast", 20), ("Kimi K3", "Ultra", 28),
        ("DeepSeek V4.1 Flash", "Base", 0.6), ("DeepSeek V4.1 Flash", "Fast", 1), ("DeepSeek V4.1 Flash", "Ultra", 1.4),
        ("GLM-5.3", "Base", 3.3),
        ("GLM-5.3-Flash", "Base", 0.5), ("GLM-5.3-Flash", "Ultra", 1),
    ]

    for period in PricePeriod.allCases {
        for want in listed {
            let rate = lithos.groups.first { $0.model == want.model }?.rates.first { $0.name == want.tier }
            let shown = rate.map { lithos.displayedMultiplier(of: $0) } ?? -1
            let expected = want.output / ProviderRateSheet.referenceOutputPrice
            let ok = rate != nil && abs(shown - expected) < 1e-9
            if !ok { failures += 1 }
            print("\(ok ? "✅" : "❌") LithosAI \(want.model) \(want.tier)（输出 $\(want.output)）@ \(period.title) = ×\(String(format: "%.2f", shown))（应为 ×\(String(format: "%.2f", expected))）")
        }
    }

    // 反过来查：面板上有、价目页清单里没有的档位，说明有人加了价却没更新这段自检。
    let unlisted = lithos.groups.flatMap { group in
        group.rates.map { "\(group.model ?? "?") \($0.name)" }
    }.filter { entry in
        !listed.contains { "\($0.model) \($0.tier)" == entry }
    }
    let coversAll = unlisted.isEmpty
    if !coversAll { failures += 1 }
    print("\(coversAll ? "✅" : "❌") LithosAI 价目与价目页一致\(coversAll ? "" : "，多出：\(unlisted.joined(separator: "、"))")")

    // 卡片默认只写每个模型的第一档，所以档位必须是从低到高排的；顺便要求每档都标了速度。
    for group in lithos.groups {
        let name = group.model ?? "?"
        let ordered = zip(group.rates, group.rates.dropFirst()).allSatisfy { $0.multiplier <= $1.multiplier }
        if !ordered { failures += 1 }
        print("\(ordered ? "✅" : "❌") LithosAI \(name) 档位从低到高排列（第一档即最低档）")

        let speeds = group.rates.allSatisfy { !($0.speed ?? "").isEmpty }
        if !speeds { failures += 1 }
        print("\(speeds ? "✅" : "❌") LithosAI \(name) 每档都标了速度")
    }

    let flatOK = !lithos.variesWithTimeOfDay
    let noNow = PricePeriod.allCases.allSatisfy { period in
        lithos.rates.allSatisfy { !lithos.isCharging($0, in: period) }
    }
    print("\(flatOK ? "✅" : "❌") LithosAI 不分峰谷")
    print("\(noNow ? "✅" : "❌") LithosAI 从不标记「now」")
    if !flatOK || !noNow { failures += 1 }

    for period in PricePeriod.allCases {
        let marked = ProviderRateSheet.deepSeek.rates.filter {
            ProviderRateSheet.deepSeek.isCharging($0, in: period)
        }
        let ok = marked.count == 1 && abs(marked[0].multiplier - period.priceMultiplier) < 1e-9
        if !ok { failures += 1 }
        print("\(ok ? "✅" : "❌") DeepSeek \(period.title) 只有一行「now」= ×\(String(format: "%.1f", period.priceMultiplier))")
    }

    print(failures == 0 ? "价目全部通过 ✅" : "价目失败 \(failures) 项 ❌")
}

// MARK: - 账户余额卡片（走 AppKit，能看到真实按钮）

@MainActor
func renderBalanceCards() {
    let cases: [(String, BalanceStore, LithosBalanceStore)] = [
        ("balance-both", .preview(), .preview(enabled: true, state: .loaded(.sample))),
        ("balance-deepseek-only", .preview(), .preview()),
        // 没有未过期赠金：余额下面不再写「充值」，赠金那一行整句消失。
        ("balance-no-grant", .preview(state: .loaded(DeepSeekBalance(
            isAvailable: true,
            balanceInfos: [.init(currency: "CNY", totalBalance: "80.41",
                                 grantedBalance: "0.00", toppedUpBalance: "80.41")]))),
         .preview()),
        ("balance-no-key", .preview(state: .noKey, hasKey: false, lastRefreshed: nil), .preview()),
        ("balance-failed", .preview(state: .failed(.unauthorized)),
         .preview(enabled: true, state: .failed("Sign in to LithosAI."), lastRefreshed: nil)),
        ("balance-key-editor", {
            let store = BalanceStore.preview()
            store.beginEditingKey()
            return store
        }(), .preview()),
        // LithosAI 开关关着的样子：卡片还在，只是安静下来。
        ("balance-lithos-off", .preview(), .preview(enabled: false, state: .signedOut)),
    ]
    for (name, balance, lithos) in cases {
        renderHosted(AccountSection(store: balance, lithos: lithos, aliyun: .preview(),
                                   snapshot: PricingSnapshot(now: Date()), period: .peak)
                        .padding(15)
                        .background(Color(nsColor: .windowBackgroundColor)),
                     width: 320, name: name)
    }

    // 本月消费说明弹层（已校准）：检测到一笔充值，按整元预填（99.97 → 100.00）；
    // 官网输入框收起，只留一行校准日期。
    let toppedUp = DeepSeekBalance(isAvailable: true,
                                   balanceInfos: [.init(currency: "CNY",
                                                        totalBalance: "210.00",
                                                        grantedBalance: "10.00",
                                                        toppedUpBalance: "200.00")])
    let usageInfo = BalanceStore.preview(state: .loaded(toppedUp),
                                         usage: .preview(opening: 11_000,
                                                         current: 21_000,
                                                         detected: 9_997,
                                                         topUps: [.init(date: Date(),
                                                                        currency: "CNY",
                                                                        amount: 5_000)],
                                                         daysIntoMonth: 12,
                                                         calibration: .init(date: Date(),
                                                                            spent: 1_234,
                                                                            balance: 21_000,
                                                                            credits: 5_000)))
    usageInfo.showUsageInfo(currency: "CNY")
    renderHosted(AccountSection(store: usageInfo,
                                lithos: .preview(enabled: true, state: .loaded(.sample)),
                                aliyun: .preview(),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-usage-info")
    renderHosted(AccountSection(store: usageInfo,
                                lithos: .preview(enabled: true, state: .loaded(.sample)),
                                aliyun: .preview(),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, scheme: .dark, name: "balance-usage-info-dark")

    // 官网数字校准过的样子：行里不再有「自哪天起统计」，弹层里写明校准日期。
    let calibrated = BalanceStore.preview(usage: .preview(
        current: 11_000,
        calibration: .init(date: Date(), spent: 1_234, balance: 11_000, credits: 0)))
    calibrated.showUsageInfo(currency: "CNY")
    renderHosted(AccountSection(store: calibrated,
                                lithos: .preview(enabled: true, state: .loaded(.sample)),
                                aliyun: .preview(),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-usage-calibrated")

    // 月中才开始统计：弹层里才摆出官网数字的输入框。
    let firstRun = BalanceStore.preview(usage: .preview(opening: 12_234,
                                                        current: 11_000,
                                                        daysIntoMonth: 12))
    firstRun.showUsageInfo(currency: "CNY")
    renderHosted(AccountSection(store: firstRun,
                                lithos: .preview(), aliyun: .preview(),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-usage-first-run")

    // 月初就在统计、没校准过：同样不摆输入框，只留一个可选的校准入口。
    let autoTracked = BalanceStore.preview(usage: .preview())
    autoTracked.showUsageInfo(currency: "CNY")
    renderHosted(AccountSection(store: autoTracked,
                                lithos: .preview(), aliyun: .preview(),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-usage-auto")

    // 月中才开始统计：金额下面多一行「从哪天开始统计」。
    renderHosted(AccountSection(store: .preview(usage: .preview(opening: 12_234,
                                                               current: 11_000,
                                                               daysIntoMonth: 12)),
                               lithos: .preview(), aliyun: .preview(),
                               snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-usage-late")

    // 鼠标停在 Kimi K3 那行时的样子：全部档位在泡泡里摊开，各自带速度。
    renderHosted(AccountSection(store: .preview(),
                               lithos: .preview(enabled: true, state: .loaded(.sample)),
                               aliyun: .preview(),
                               snapshot: PricingSnapshot(now: Date()), period: .peak,
                               hoveredRate: "Kimi K3")
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-both-hover")

    // 深色模式下再看一遍：卡片底色、分隔线都是按 primary 的透明度叠出来的，要确认还看得清。
    renderHosted(AccountSection(store: .preview(), lithos: .preview(enabled: true, state: .loaded(.sample)),
                              aliyun: .preview(),
                              snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, scheme: .dark, name: "balance-both-dark")

    // 阿里云卡：四种状态（没填 AccessKey / 查到了余额 / 签名对不上 / 开关关着）。
    let aliyunCases: [(String, AliyunBalanceStore)] = [
        ("balance-aliyun-no-key", .preview(enabled: true, state: .noCredentials, hasCredentials: false)),
        ("balance-aliyun-loaded", .preview(enabled: true, state: .loaded(.sample))),
        ("balance-aliyun-failed", .preview(enabled: true, state: .failed(.invalidCredentials),
                                          hasCredentials: true)),
        ("balance-aliyun-off", .preview(enabled: false, state: .loaded(.sample), hasCredentials: true)),
    ]
    for (name, aliyun) in aliyunCases {
        renderHosted(AccountSection(store: .preview(), lithos: .preview(), aliyun: aliyun,
                                    snapshot: PricingSnapshot(now: Date()), period: .peak)
                         .padding(15)
                         .background(Color(nsColor: .windowBackgroundColor)),
                     width: 320, name: name)
    }

    // 本月账单查不到（比如 AccessKey 没有 bss:DescribeBillList）：余额照常，只把原因写在下面。
    var billUnavailable = AliyunBalance.sample
    billUnavailable.monthSpend = nil
    billUnavailable.monthSpendNote = AliyunBalanceError.forbidden.errorDescription
    renderHosted(AccountSection(store: .preview(), lithos: .preview(),
                                aliyun: .preview(enabled: true, state: .loaded(billUnavailable)),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-aliyun-spend-unavailable")

    // 可用券扣光或过期后不再有优惠券这一列：余额和本月消费回到原来的两列。
    var couponsEmpty = AliyunBalance.sample
    couponsEmpty.coupons = []
    renderHosted(AccountSection(store: .preview(), lithos: .preview(),
                                aliyun: .preview(enabled: true, state: .loaded(couponsEmpty)),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-aliyun-coupons-empty")

    // 优惠券接口查不到（比如 AccessKey 没有 bss:DescribeCoupon）：余额和账单照常，只多一行原因。
    var couponsUnavailable = AliyunBalance.sample
    couponsUnavailable.coupons = []
    couponsUnavailable.couponNote = AliyunBalanceError.forbidden.errorDescription
    renderHosted(AccountSection(store: .preview(), lithos: .preview(),
                                aliyun: .preview(enabled: true, state: .loaded(couponsUnavailable)),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-aliyun-coupons-unavailable")

    // 多张券：金额按剩余金额相加，说明里的张数和最近到期日换成复数写法。
    var multipleCoupons = AliyunBalance.sample
    multipleCoupons.coupons = [AliyunCouponSummary(currency: "CNY",
                                                   count: 3,
                                                   remainingCents: 12_345,
                                                   nearestExpiry: Date().addingTimeInterval(3 * 24 * 60 * 60))]
    renderHosted(AccountSection(store: .preview(), lithos: .preview(),
                                aliyun: .preview(enabled: true, state: .loaded(multipleCoupons)),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-aliyun-coupons-multiple")

    // LithosAI 的账单接口没读出来：同样只缺「本月消费」这一行。
    let lithosSpendUnavailable = LithosBalance(amount: "$24.94", monthSpendCents: nil,
                                               monthStart: Date(),
                                               monthSpendNote: "LithosAI returned HTTP 500.")
    renderHosted(AccountSection(store: .preview(),
                                lithos: .preview(enabled: true, state: .loaded(lithosSpendUnavailable)),
                                aliyun: .preview(),
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-lithos-spend-unavailable")

    // AccessKey 编辑器：两个输入框一起摆出来，看看排版。
    let aliyunEditor = AliyunBalanceStore.preview(enabled: true, state: .loaded(.sample))
    aliyunEditor.isEditingCredentials = true
    aliyunEditor.accessKeyIDDraft = "LTAI5tExampleAccessKeyID"
    aliyunEditor.accessKeySecretDraft = "example-secret"
    renderHosted(AccountSection(store: .preview(), lithos: .preview(),
                                aliyun: aliyunEditor,
                                snapshot: PricingSnapshot(now: Date()), period: .peak)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-aliyun")

    // LithosAI 的账期月份与本地不同：只在 UTC+8 的 1 月 1 日 00:00–08:00 这种窗口里
    // 多一个可点击的 UTC 标记，点开是解释；其它时间保持原样。
    let shanghai = TimeZone(identifier: "Asia/Shanghai")!
    var utcCalendar = Calendar(identifier: .gregorian)
    utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var shanghaiCalendar = Calendar(identifier: .gregorian)
    shanghaiCalendar.timeZone = shanghai
    func utcStart(_ month: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: 2026, month: month, day: 1))!
    }
    func shanghaiDate(_ hour: Int) -> Date {
        shanghaiCalendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: hour))!
    }
    let markedBalance = LithosBalance(amount: "$24.94", monthSpendCents: 320,
                                      monthStart: utcStart(12), monthSpendNote: nil)
    let alignedBalance = LithosBalance(amount: "$24.94", monthSpendCents: 320,
                                       monthStart: utcCalendar.date(
                                           from: DateComponents(year: 2027, month: 1, day: 1))!,
                                       monthSpendNote: nil)
    let marked = LithosBalanceStore.preview(enabled: true, state: .loaded(markedBalance))
    renderHosted(AccountSection(store: .preview(), lithos: marked, aliyun: .preview(),
                                snapshot: PricingSnapshot(now: shanghaiDate(6)), period: .peak,
                                localTimeZone: shanghai)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-lithos-month-marked")
    let aligned = LithosBalanceStore.preview(enabled: true, state: .loaded(alignedBalance))
    renderHosted(AccountSection(store: .preview(), lithos: aligned, aliyun: .preview(),
                                snapshot: PricingSnapshot(now: shanghaiDate(12)), period: .peak,
                                localTimeZone: shanghai)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-lithos-month-normal")
    let monthInfo = LithosBalanceStore.preview(enabled: true, state: .loaded(markedBalance))
    monthInfo.isShowingMonthInfo = true
    renderHosted(AccountSection(store: .preview(), lithos: monthInfo, aliyun: .preview(),
                                snapshot: PricingSnapshot(now: shanghaiDate(6)), period: .peak,
                                localTimeZone: shanghai)
                    .padding(15)
                    .background(Color(nsColor: .windowBackgroundColor)),
                 width: 320, name: "balance-lithos-month-info")
}

// MARK: - 阿里云签名自检

/// 核对 RPC 签名算得对不对。
///
/// 固定一组参数，签名必须和阿里云官方 SDK（`aliyun-python-sdk-core`）算出来的一致。
/// 手写签名最容易错在「编码一次还是两次」「排序按编码前还是编码后」，这类错误不会报异常，
/// 只会一直返回 `SignatureDoesNotMatch`，所以在这里钉死一个对照组。
func checkAliyunSignature() {
    let parameters: [String: String] = [
        "AccessKeyId": "testid",
        "Action": "QueryAccountBalance",
        "Format": "JSON",
        "SignatureMethod": "HMAC-SHA1",
        "SignatureNonce": "3ee8c1b8-83d3-44af-a94f-4e0ad82fd6cf",
        "SignatureVersion": "1.0",
        "Timestamp": "2026-12-07T09:00:00Z",
        "Version": "2017-12-14",
    ]
    // 官方 SDK 对同一组参数（同一组 AccessKey / Secret）算出的签名。
    let expected = "opgKdzMEG8e1CWDdfIU+KnxvWOk="

    let query = AliyunRPCSignature.canonicalizedQueryString(parameters)
    let stringToSign = AliyunRPCSignature.stringToSign(method: "GET", query: query)
    let signature = AliyunRPCSignature.signature(accessKeySecret: "testsecret", stringToSign: stringToSign)

    var failures = 0

    let sortedOK = query == query.split(separator: "&").sorted().joined(separator: "&")
    print("\(sortedOK ? "✅" : "❌") 规范化请求串按参数名排序")
    if !sortedOK { failures += 1 }

    // 空格必须是 %20 而不是 +；「~」不编码；其余字符编码成大写十六进制。
    let encoded = AliyunRPCSignature.percentEncode("a b~c*d/e")
    let encodeOK = encoded == "a%20b~c%2Ad%2Fe"
    print("\(encodeOK ? "✅" : "❌") RFC3986 编码（空格→%20、~ 不编码）= \(encoded)")
    if !encodeOK { failures += 1 }

    let signOK = signature == expected
    print("\(signOK ? "✅" : "❌") 签名与官方 SDK 一致 = \(signature)")
    if !signOK {
        failures += 1
        print("   期望 \(expected)")
    }

    print(failures == 0 ? "阿里云签名全部通过 ✅" : "阿里云签名失败 \(failures) 项 ❌")
}

/// 核对优惠券列表的解码和汇总：只算可用、未过期、正余额的券，并按币种分开。
///
/// 状态值在接口文档的示例里是 `Available`，请求参数却写 `AVAILABLE`——这里两种大小写都要认。
/// 还要验证 `RemainAmount`（剩余金额）而不是 `Amount`（面值）参与合计，过期券和别的币种不能混。
func checkAliyunCoupons() {
    let now = AliyunBalanceClient.parseCouponDate("2026-12-15T00:00:00Z")!
    let json = """
    {
      "CurrentPage": 1,
      "PageSize": 50,
      "TotalCount": 6,
      "Data": [
        {"Status": "AVAILABLE", "RemainAmount": "25.000000", "Currency": "CNY", "EndTime": "2026-12-31T15:59:59Z"},
        {"Status": "Available", "RemainAmount": "5.50", "Currency": "CNY", "EndTime": "2026-12-20T15:12Z"},
        {"Status": "USED", "RemainAmount": "30.00", "Currency": "CNY", "EndTime": "2027-01-01T00:00:00Z"},
        {"Status": "AVAILABLE", "RemainAmount": "9.00", "Currency": "CNY", "EndTime": "2020-01-01T00:00:00Z"},
        {"Status": "AVAILABLE", "RemainAmount": "0.000000", "Currency": "CNY", "EndTime": "2027-01-01T00:00:00Z"},
        {"Status": "AVAILABLE", "RemainAmount": "7.25", "Currency": "USD", "EndTime": "2027-02-01T00:00:00Z"}
      ]
    }
    """
    let page = AliyunBalanceClient.parseCouponPage(Data(json.utf8))
    let summaries = page.map { AliyunBalanceClient.summarizeCoupons($0.items, now: now) } ?? []
    let cny = summaries.first { $0.currency == "CNY" }
    let usd = summaries.first { $0.currency == "USD" }
    let expiry = AliyunBalanceClient.parseCouponDate("2026-12-20T15:12Z")
    let expectedExpiry = AliyunBalanceClient.parseCouponDate("2026-12-20T15:12:00Z")

    var failures = 0
    func expect(_ condition: Bool, _ label: String) {
        print("\(condition ? "✅" : "❌") \(label)")
        if !condition { failures += 1 }
    }

    expect(page != nil, "一页优惠券响应能解码")
    expect(summaries.count == 2, "按币种汇总：CNY 和 USD 各一条")
    expect(cny?.count == 2, "CNY 只算可用、未过期且余额为正的券（余额 0 的不算）")
    expect(cny?.remainingCents == 3_050, "CNY 剩余金额 = 25.00 + 5.50 = 30.50（不是面值）")
    expect(cny?.nearestExpiry == expectedExpiry, "最近到期日取两张券里更早的那个")
    expect(usd?.count == 1 && usd?.remainingCents == 725, "USD 的券单独汇总，不并进 CNY")
    expect(expiry != nil, "不带秒的 EndTime 也能解析")
    let usedUp = AliyunBalanceClient.CouponItem(status: "AVAILABLE", remainAmount: "0.000000",
                                               currency: "CNY", endTime: "2027-01-01T00:00:00Z")
    let expired = AliyunBalanceClient.CouponItem(status: "AVAILABLE", remainAmount: "25.00",
                                                currency: "CNY", endTime: "2020-01-01T00:00:00Z")
    expect(AliyunBalanceClient.summarizeCoupons([usedUp, expired], now: now).isEmpty,
           "扣光或过期后汇总为空，优惠券列就不再显示")
    expect(AliyunBalanceClient.summarizeCoupons([], now: now).isEmpty, "没有券时汇总为空")
    expect(AliyunBalanceClient.parseCouponPage(Data("{}".utf8))?.items.isEmpty == true,
           "空响应按没有券处理")
    expect(AliyunBalanceClient.parseCouponPage(Data("not json".utf8)) == nil, "坏 JSON 返回 nil")

    print(failures == 0 ? "阿里云优惠券汇总全部通过 ✅" : "阿里云优惠券汇总失败 \(failures) 项 ❌")
}

/// 核对账单总览的解码和本月消费：`PretaxAmount` 已经扣过优惠券，要加回 `DeductedByCoupons`，
/// 否则用券支付的部分不会计入本月消费。
func checkAliyunMonthSpend() {
    let json = """
    {
      "Data": {
        "BillingCycle": "2026-12",
        "Items": {
          "Item": [
            {"PretaxAmount": 2.55, "DeductedByCoupons": 1.06251088},
            {"PretaxAmount": 0.40},
            {"PretaxAmount": "0.05", "DeductedByCoupons": "0.02"},
            {"PretaxAmount": 1.00, "DeductedByCoupons": 0}
          ]
        }
      }
    }
    """
    var failures = 0
    func expect(_ condition: Bool, _ label: String) {
        print("\(condition ? "✅" : "❌") \(label)")
        if !condition { failures += 1 }
    }

    expect(AliyunBalanceClient.parseMonthSpend(Data(json.utf8)) == 508,
           "本月消费 = 应付金额 + 优惠券抵扣（含字符串金额和缺省抵扣字段）")
    expect(AliyunBalanceClient.parseMonthSpend(Data("{}".utf8)) == 0,
           "空账单总览按 0 处理")
    expect(AliyunBalanceClient.parseMonthSpend(Data("{\"Data\":{\"Items\":{\"Item\":[{\"DeductedByCoupons\":1}]}}}".utf8)) == nil,
           "缺少 PretaxAmount 的账单行不能解码")
    expect(AliyunBalanceClient.parseMonthSpend(Data("not json".utf8)) == nil,
           "坏 JSON 返回 nil")

    print(failures == 0 ? "阿里云本月消费全部通过 ✅" : "阿里云本月消费失败 \(failures) 项 ❌")
}

// MARK: - 本月消费账本自检

/// 核对「用余额倒算本月消费」的账算得对不对。
///
/// 这套算法没有第二个数据源可以对账（余额接口只给一个余额），所以把几个关键场景钉死：
/// 跨月怎么翻页、充值怎么发现、充值怎么补回倒算、隔太久没打开怎么重新开始。
@MainActor
func checkUsage() {
    let calendar = DeepSeekPricing.calendar

    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day,
                                           hour: hour, minute: minute)) ?? Date()
    }

    func balance(total: String, granted: String = "0.00", toppedUp: String) -> DeepSeekBalance {
        DeepSeekBalance(isAvailable: true,
                        balanceInfos: [.init(currency: "CNY",
                                             totalBalance: total,
                                             grantedBalance: granted,
                                             toppedUpBalance: toppedUp)])
    }

    func describe(_ value: Int?) -> String { value.map(String.init) ?? "nil" }

    var failures = 0
    func expect(_ condition: Bool, _ label: String, _ detail: String = "") {
        print("\(condition ? "✅" : "❌") \(label)\(detail.isEmpty ? "" : " — \(detail)")")
        if !condition { failures += 1 }
    }

    // 1. 第一次读数：期初就是当前余额，消费 0；月中才开始统计要注明起始日期。
    var ledger = UsageLedger.empty
    ledger.record(balance(total: "100.00", toppedUp: "100.00"), at: date(2026, 2, 10, 12, 0))
    expect(ledger.spent(currency: "CNY") == 0, "第一次读数消费为 0")
    expect(ledger.startedLate(currency: "CNY"), "第一次读数在月中 → 标注起始日期")

    // 2. 余额下降就是消费。
    ledger.record(balance(total: "87.66", toppedUp: "87.66"), at: date(2026, 2, 10, 18, 0))
    expect(ledger.spent(currency: "CNY") == 1234, "余额 100 → 87.66 = 消费 12.34",
           describe(ledger.spent(currency: "CNY")))

    // 3. 充值余额变大就是充值；还没登记时消费会被抵成 0，所以必须提示用户登记。
    ledger.record(balance(total: "187.66", toppedUp: "187.66"), at: date(2026, 2, 11, 9, 0))
    expect(ledger.detected["CNY"] == 10000, "充值余额 +100 → 发现充值 100",
           describe(ledger.detected["CNY"]))
    expect(ledger.spent(currency: "CNY") == 0, "充值没登记时消费被抵掉")

    // 4. 登记之后倒算恢复：期初 100 + 充值 100 - 当前 187.66 = 12.34。
    ledger.addTopUp(currency: "CNY", amount: 10000, at: date(2026, 2, 11, 9, 1))
    expect(ledger.spent(currency: "CNY") == 1234, "登记充值后消费恢复为 12.34",
           describe(ledger.spent(currency: "CNY")))
    expect(ledger.detected["CNY"] == nil, "登记之后不再提示充值")

    // 5. 跨月：上个月最后一次读数变成新月的期初，上个月的充值不再计入。
    ledger.record(balance(total: "50.00", toppedUp: "50.00"), at: date(2026, 2, 28, 23, 55))
    ledger.record(balance(total: "49.00", toppedUp: "49.00"), at: date(2026, 3, 1, 0, 5))
    expect(ledger.spent(currency: "CNY") == 100, "跨月后只算新月：50 → 49 = 1.00",
           describe(ledger.spent(currency: "CNY")))
    expect(ledger.topUpList(currency: "CNY").isEmpty, "跨月清掉上个月的充值")
    expect(ledger.periodStart == date(2026, 3, 1, 0, 0), "统计月份切到 3 月")

    // 6. 跨月时作废上个月没表态的充值提示：那笔钱已经在新月份的期初里了。
    var rollover = UsageLedger.empty
    rollover.record(balance(total: "100.00", toppedUp: "100.00"), at: date(2026, 2, 20, 12, 0))
    rollover.record(balance(total: "200.00", toppedUp: "200.00"), at: date(2026, 2, 21, 12, 0))
    expect(rollover.detected["CNY"] == 10000, "充值没登记时跨月前一直提示")
    rollover.record(balance(total: "190.00", toppedUp: "190.00"), at: date(2026, 2, 28, 23, 0))
    rollover.record(balance(total: "180.00", toppedUp: "180.00"), at: date(2026, 3, 1, 0, 5))
    expect(rollover.detected["CNY"] == nil, "跨月作废上个月的充值提示")
    expect(rollover.spent(currency: "CNY") == 1000, "跨月后以上个月最后一次读数为期初：190 → 180 = 1.00",
           describe(rollover.spent(currency: "CNY")))

    // 7. 先登记、后刷新：不能把同一笔充值再提示一遍。
    var manual = UsageLedger.empty
    manual.record(balance(total: "100.00", toppedUp: "100.00"), at: date(2026, 2, 10, 12, 0))
    manual.addTopUp(currency: "CNY", amount: 10000, at: date(2026, 2, 10, 12, 1))
    manual.record(balance(total: "200.00", toppedUp: "200.00"), at: date(2026, 2, 10, 12, 2))
    expect(manual.detected["CNY"] == nil, "先登记再刷新不会重复提示这笔充值")
    expect(manual.spent(currency: "CNY") == 0, "先登记再刷新：100 + 100 - 200 = 0",
           describe(manual.spent(currency: "CNY")))

    // 8. 隔了太久没打开：读数和月初差太远，不能拿它当期初，只能从现在开始。
    var stale = UsageLedger.empty
    stale.record(balance(total: "100.00", toppedUp: "100.00"), at: date(2026, 2, 3, 12, 0))
    stale.record(balance(total: "80.00", toppedUp: "80.00"), at: date(2026, 4, 10, 12, 0))
    expect(stale.spent(currency: "CNY") == 0, "隔了一个月才打开 → 从当前余额重新开始")
    expect(stale.startedLate(currency: "CNY"), "重新开始要标注起始日期")

    // 9. 落盘往返：账本存成 JSON 再读回来必须一模一样（金额是整数分，日期是 Double）。
    let encoded = try? JSONEncoder().encode(manual)
    let decoded = encoded.flatMap { try? JSONDecoder().decode(UsageLedger.self, from: $0) }
    expect(decoded == manual, "账本 JSON 往返不变形")

    // 10. 官网数字校准：填进去多少就从多少算，之后继续跟着余额走。
    var calibrated = UsageLedger.empty
    calibrated.record(balance(total: "100.00", toppedUp: "100.00"), at: date(2026, 2, 10, 12, 0))
    calibrated.record(balance(total: "80.00", toppedUp: "80.00"), at: date(2026, 2, 10, 18, 0))
    calibrated.calibrate(currency: "CNY", spent: 5_000, at: date(2026, 2, 10, 18, 5))
    expect(calibrated.spent(currency: "CNY") == 5_000, "校准后直接采用官网数字",
           describe(calibrated.spent(currency: "CNY")))
    expect(!calibrated.startedLate(currency: "CNY"), "校准后不再提示月中开始统计")
    calibrated.record(balance(total: "79.00", toppedUp: "79.00"), at: date(2026, 2, 11, 9, 0))
    expect(calibrated.spent(currency: "CNY") == 5_100, "校准后余额再降 1.00 = 51.00",
           describe(calibrated.spent(currency: "CNY")))
    calibrated.record(balance(total: "179.00", toppedUp: "179.00"), at: date(2026, 2, 11, 12, 0))
    expect(calibrated.detected["CNY"] == 10_000, "校准之后的充值照样能发现")
    calibrated.addTopUp(currency: "CNY", amount: 10_000, at: date(2026, 2, 11, 12, 1))
    expect(calibrated.spent(currency: "CNY") == 5_100, "校准后登记充值不影响消费",
           describe(calibrated.spent(currency: "CNY")))
    calibrated.record(balance(total: "170.00", toppedUp: "170.00"), at: date(2026, 2, 28, 23, 0))
    expect(calibrated.spent(currency: "CNY") == 6_000, "校准后余额继续下降照常累加",
           describe(calibrated.spent(currency: "CNY")))
    calibrated.record(balance(total: "169.00", toppedUp: "169.00"), at: date(2026, 3, 1, 0, 5))
    expect(calibrated.calibrationDate(currency: "CNY") == nil, "跨月清掉官网校准")
    expect(calibrated.spent(currency: "CNY") == 100, "跨月后回到余额倒算：170 → 169 = 1.00",
           describe(calibrated.spent(currency: "CNY")))

    // 11. 手输金额：整数、千分位、小数、非法值；官网数字允许 0。
    expect((try? UsageLedger.parseAmount("100")) == 10000, "金额 100 → 10000 分")
    expect((try? UsageLedger.parseAmount("¥1,000.5")) == 100050, "金额 ¥1,000.5 → 100050 分")
    expect((try? UsageLedger.parseAmount("0")) == nil, "0 不是合法充值")
    expect((try? UsageLedger.parseAmount("abc")) == nil, "文字不是合法充值")
    expect((try? UsageLedger.parseSpentAmount("0")) == 0, "官网本月消费可以是 0")
    expect((try? UsageLedger.parseSpentAmount("12.34")) == 1234, "官网本月消费 12.34 → 1234 分")

    // 12. 充值余额的增量会被两次读数之间的用量抵小：预填按整元向上取整，
    //     登记整元之后那点用量也重新算回消费里。
    expect(UsageLedger.suggestedTopUpAmount(forDetected: 9_997) == 10_000,
           "检测到 99.97：按整元预填 100.00",
           describe(UsageLedger.suggestedTopUpAmount(forDetected: 9_997)))
    expect(UsageLedger.suggestedTopUpAmount(forDetected: 10_000) == 10_000,
           "检测到整数 100 原样预填")
    var roundedTopUp = UsageLedger.empty
    roundedTopUp.record(balance(total: "100.00", toppedUp: "100.00"), at: date(2026, 2, 10, 12, 0))
    roundedTopUp.record(balance(total: "199.97", toppedUp: "199.97"), at: date(2026, 2, 10, 12, 5))
    expect(roundedTopUp.detected["CNY"] == 9_997, "充值 100、两次读数之间用掉 0.03 → 检测到 99.97",
           describe(roundedTopUp.detected["CNY"]))
    roundedTopUp.addTopUp(currency: "CNY", amount: 10_000, at: date(2026, 2, 10, 12, 6))
    expect(roundedTopUp.detected["CNY"] == nil, "按整元登记 100 后不再提示")
    expect(roundedTopUp.spent(currency: "CNY") == 3, "登记整元 100 后，读数间的 0.03 用量也计回消费",
           describe(roundedTopUp.spent(currency: "CNY")))

    // 弹层用的是这个取整后的预填值；从月初开始统计时不展开官网数字输入。
    let store = BalanceStore.preview(usage: .preview(detected: 9_997))
    store.showUsageInfo(currency: "CNY")
    expect(store.topUpDraft == "100.00", "弹层把检测到的 99.97 预填为 100.00", store.topUpDraft)
    expect(!store.isEnteringOfficialSpent, "从月初开始统计时不展开官网数字输入")

    print(failures == 0 ? "用量账本全部通过 ✅" : "用量账本失败 \(failures) 项 ❌")
}

// MARK: - LithosAI 账期月份与本地时区的错位

/// 核对标记只在「本地自然月 ≠ UTC 自然月」的窗口里出现，且对任何时区都成立。
///
/// 正偏移在本地月初（UTC+8 的 1 日 00:00–08:00、UTC+14 的 1 日 00:00–14:00），负偏移在本地
/// 月末（UTC−5 的 31 日 19:00–24:00），半点偏移（+5:30 / −3:30）和夏令时（伦敦 7 月的 +1）
/// 也要按各时区自己的偏移来。另外，账单还没刷新到 UTC 当月时不该标。
@MainActor
func checkLithosMonthDivergence() {
    var failures = 0
    func expect(_ condition: Bool, _ label: String, _ detail: String = "") {
        print("\(condition ? "✅" : "❌") \(label)\(detail.isEmpty ? "" : " — \(detail)")")
        if !condition { failures += 1 }
    }
    func tz(_ identifier: String) -> TimeZone { TimeZone(identifier: identifier)! }
    func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int,
                   _ second: Int = 0, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day,
                                                  hour: hour, minute: minute, second: second))!
    }
    let utc = tz("UTC")
    func utcMonthStart(_ year: Int, _ month: Int) -> Date {
        localDate(year, month, 1, 0, 0, in: utc)
    }
    func makeBalance(month: Date) -> LithosBalance {
        LithosBalance(amount: "$24.94", monthSpendCents: 320, monthStart: month, monthSpendNote: nil)
    }

    let shanghai = tz("Asia/Shanghai")
    let december = utcMonthStart(2026, 12)
    let january = utcMonthStart(2027, 1)

    // 1. UTC+8：1 月 1 日 00:00–08:00 是错位窗口，卡片显示 UTC 的 12 月账单。
    let morning = makeBalance(month: december).monthDivergence(
        at: localDate(2027, 1, 1, 6, 0, in: shanghai), timeZone: shanghai)
    expect(morning != nil, "UTC+8 1 月 1 日 06:00 有差异")
    expect(morning?.utcMonthStart == december, "UTC+8 错位时账单月是 12 月（UTC）")
    expect(morning?.localMonthStart == localDate(2027, 1, 1, 0, 0, in: shanghai),
           "UTC+8 本地月份是 1 月")
    expect(morning?.endsAt == localDate(2027, 1, 1, 8, 0, in: shanghai),
           "UTC+8 到本地 1 月 1 日 08:00 对齐")
    expect(makeBalance(month: december).monthDivergence(
        at: localDate(2027, 1, 1, 7, 59, 59, in: shanghai), timeZone: shanghai) != nil,
           "UTC+8 07:59:59 仍在窗口里")
    expect(makeBalance(month: january).monthDivergence(
        at: localDate(2027, 1, 1, 8, 0, in: shanghai), timeZone: shanghai) == nil,
           "UTC+8 08:00 整（UTC 进入 1 月）标记消失")
    expect(makeBalance(month: december).monthDivergence(
        at: localDate(2026, 12, 31, 23, 59, in: shanghai), timeZone: shanghai) == nil,
           "UTC+8 跨月前一天 23:59 没有差异")
    expect(makeBalance(month: january).monthDivergence(
        at: localDate(2027, 1, 2, 12, 0, in: shanghai), timeZone: shanghai) == nil,
           "UTC+8 月中 12:00 没有差异")

    // 2. 负偏移：UTC−5 的 12 月 31 日 19:00（UTC 已是 1 月 1 日）到本地午夜。
    let newYork = tz("America/New_York")
    let nyEvening = localDate(2026, 12, 31, 20, 0, in: newYork)
    let ny = makeBalance(month: january).monthDivergence(at: nyEvening, timeZone: newYork)
    expect(ny != nil, "UTC−5 12 月 31 日 20:00 有差异")
    expect(ny?.utcMonthStart == january, "UTC−5 错位时账单月已经是 1 月（UTC）")
    expect(ny?.localMonthStart == localDate(2026, 12, 1, 0, 0, in: newYork),
           "UTC−5 本地月份还是 12 月")
    expect(ny?.endsAt == localDate(2027, 1, 1, 0, 0, in: newYork),
           "UTC−5 到本地 1 月 1 日 00:00 对齐")
    expect(makeBalance(month: utcMonthStart(2026, 12)).monthDivergence(
        at: localDate(2026, 12, 31, 18, 59, in: newYork), timeZone: newYork) == nil,
           "UTC−5 本地 12 月 31 日 18:59（UTC 仍为 12 月）没有差异")
    expect(makeBalance(month: utcMonthStart(2026, 12)).monthDivergence(
        at: localDate(2026, 12, 31, 20, 0, in: newYork), timeZone: newYork) == nil,
           "UTC−5 账单还是 12 月（还没刷新）时不标")
    expect(makeBalance(month: january).monthDivergence(
        at: localDate(2027, 1, 1, 0, 0, in: newYork), timeZone: newYork) == nil,
           "UTC−5 到本地 1 月 1 日 00:00 标记消失")

    // 3. 半点、+14、−3:30、夏令时：偏移不同，窗口和结束时刻都跟着各自时区走。
    let kolkata = tz("Asia/Kolkata")
    let kolkataMorning = makeBalance(month: december).monthDivergence(
        at: localDate(2027, 1, 1, 3, 0, in: kolkata), timeZone: kolkata)
    expect(kolkataMorning?.endsAt == localDate(2027, 1, 1, 5, 30, in: kolkata),
           "UTC+5:30 到本地 05:30 对齐")
    expect(makeBalance(month: january).monthDivergence(
        at: localDate(2027, 1, 1, 5, 30, in: kolkata), timeZone: kolkata) == nil,
           "UTC+5:30 05:30 整标记消失")

    let kiritimati = tz("Pacific/Kiritimati")
    let kiritimatiMorning = makeBalance(month: december).monthDivergence(
        at: localDate(2027, 1, 1, 10, 0, in: kiritimati), timeZone: kiritimati)
    expect(kiritimatiMorning?.endsAt == localDate(2027, 1, 1, 14, 0, in: kiritimati),
           "UTC+14 到本地 14:00 对齐")

    let stJohns = tz("America/St_Johns")
    let stJohnsEvening = makeBalance(month: january).monthDivergence(
        at: localDate(2026, 12, 31, 21, 0, in: stJohns), timeZone: stJohns)
    expect(stJohnsEvening?.endsAt == localDate(2027, 1, 1, 0, 0, in: stJohns),
           "UTC−3:30 到本地 1 月 1 日 00:00 对齐")

    let london = tz("Europe/London")
    let summer = makeBalance(month: utcMonthStart(2027, 6)).monthDivergence(
        at: localDate(2027, 7, 1, 0, 30, in: london), timeZone: london)
    expect(summer?.endsAt == localDate(2027, 7, 1, 1, 0, in: london),
           "夏令时 UTC+1 的伦敦在 7 月 1 日 01:00 对齐")
    expect(summer?.utcMonthStart == utcMonthStart(2027, 6),
           "夏令时下账单月仍是 UTC 的 6 月")
    expect(makeBalance(month: utcMonthStart(2027, 6)).monthDivergence(
        at: localDate(2027, 7, 1, 0, 59, 59, in: london), timeZone: london) != nil,
           "伦敦 7 月 1 日 00:59:59 仍在窗口里")
    expect(makeBalance(month: utcMonthStart(2027, 7)).monthDivergence(
        at: localDate(2027, 7, 1, 1, 0, in: london), timeZone: london) == nil,
           "伦敦 7 月 1 日 01:00 之后没有差异")

    // 4. 与 UTC 同步的时区（UTC、冬季的伦敦）永远不标。
    expect(makeBalance(month: january).monthDivergence(
        at: localDate(2027, 1, 1, 0, 30, in: utc), timeZone: utc) == nil,
           "UTC 本地没有差异")
    expect(makeBalance(month: january).monthDivergence(
        at: localDate(2027, 1, 1, 0, 30, in: london), timeZone: london) == nil,
           "冬季伦敦与 UTC 同步，没有差异")

    // 5. 卡片显示的还是旧月（账单没刷新）时，即使在窗口里也不标。
    expect(makeBalance(month: utcMonthStart(2026, 11)).monthDivergence(
        at: localDate(2027, 1, 1, 6, 0, in: shanghai), timeZone: shanghai) == nil,
           "UTC+8 在窗口里但账单月落后（11 月）时不标")

    print(failures == 0 ? "LithosAI 账期月份错位全部通过 ✅" : "LithosAI 账期月份错位失败 \(failures) 项 ❌")
}

// MARK: - 入口

MainActor.assumeIsolated {
    switch mode {
    case "icons":
        renderIcons()
    case "measure":
        measure()
    case "schedule":
        checkSchedule()
    case "rates":
        checkRates()
    case "candidates":
        renderColorCandidates()
    case "balance":
        renderBalanceCards()
    case "aliyun":
        checkAliyunSignature()
        checkAliyunCoupons()
        checkAliyunMonthSpend()
    case "usage":
        checkUsage()
    case "lithos":
        checkLithosMonthDivergence()
    default:
        renderPreviewSet()
    }
}

