//
//  MontereyCompat.swift
//  Mac小助手 · macOS 12 兼容层
//
//  macOS 12 (Monterey) 上没有 SwiftUI 的 `Grid` / `GridRow`（13.0 才引入），
//  也没有可用的 `ViewThatFits` / `Layout` 协议。这里提供轻量等价物：
//
//    MAGrid / MAGridRow   —— 近似 Grid / GridRow 的容器：
//                            外层用 VStack 纵向堆叠每一行，行内用 HStack 按水平间距排布，
//                            行高与纵向间距由 MAGrid 统一控制。
//    maGridCellColumns    —— 近似 `.gridCellColumns(n)`：表示内容跨列。
//                            （行内没有固定列宽，跨列在视觉上等价于「占满整行剩余宽度」。）
//
//  与系统 Grid 的已知差异（仅影响 4 列表单的列对齐观感，不影响功能）：
//    * 系统 Grid 会把同一列的所有单元格对齐到该列最宽者；本实现在 macOS 12 上
//      没有 Layout 协议可用来做两趟测量，因此每行按内容自适应宽度，
//      列与列之间可能出现 1–2 个字符的错位。
//    * 需要精确对齐的地方，调用方应显式给标签加 `.frame(width:alignment:)`。
//

import SwiftUI
import AppKit

// MARK: - 环境值：把 MAGrid 的间距传给内部的 MAGridRow

// 注意：这里刻意不对 `Alignment` 做 `switch`/`Equatable` 比较 ——
// SwiftUI 的 `Alignment` 没有公开的 Equatable 语义，用 `alignment.horizontal`
// 直接参与 `VStack`/`HStack` 的对齐参数，既省一次映射也不会踩类型约束。
struct MAGridMetrics {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8
    var horizontalAlignment: HorizontalAlignment = .center
}

private struct MAGridMetricsKey: EnvironmentKey {
    static let defaultValue = MAGridMetrics()
}

extension EnvironmentValues {
    var maGridMetrics: MAGridMetrics {
        get { self[MAGridMetricsKey.self] }
        set { self[MAGridMetricsKey.self] = newValue }
    }
}

// MARK: - MAGrid

/// `Grid` 的 macOS 12 等价物。
struct MAGrid<Content: View>: View {
    private let horizontalSpacing: CGFloat
    private let verticalSpacing: CGFloat
    private let horizontalAlignment: HorizontalAlignment
    private let content: Content

    init(
        alignment: Alignment = .center,
        horizontalSpacing: CGFloat? = nil,
        verticalSpacing: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.horizontalAlignment = alignment.horizontal
        self.horizontalSpacing = horizontalSpacing ?? 8
        self.verticalSpacing = verticalSpacing ?? 8
        self.content = content()
    }

    var body: some View {
        VStack(alignment: horizontalAlignment, spacing: verticalSpacing) {
            content
        }
        .environment(
            \.maGridMetrics,
            MAGridMetrics(
                horizontalSpacing: horizontalSpacing,
                verticalSpacing: verticalSpacing,
                horizontalAlignment: horizontalAlignment
            )
        )
    }
}

// MARK: - MAGridRow

/// `GridRow` 的 macOS 12 等价物：一行，行内子视图按 MAGrid 的水平间距排布。
struct MAGridRow<Content: View>: View {
    private let rowAlignment: VerticalAlignment
    private let content: Content
    @Environment(\.maGridMetrics) private var metrics

    init(
        alignment: VerticalAlignment = .center,
        @ViewBuilder content: () -> Content
    ) {
        self.rowAlignment = alignment
        self.content = content()
    }

    var body: some View {
        HStack(alignment: rowAlignment, spacing: metrics.horizontalSpacing) {
            content
        }
        .frame(
            maxWidth: .infinity,
            alignment: Alignment(horizontal: metrics.horizontalAlignment, vertical: .center)
        )
    }
}

// MARK: - 列相关修饰符的等价实现

extension View {
    /// 等价于 `.maGridCellColumns(_:)`。macOS 12 上没有真正的列模型，
    /// 这里让内容自然占满行内剩余宽度。
    func maGridCellColumns(_ count: Int = 1) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 等价于 `.maGridColumnAlignment(_:)`。macOS 12 上没有列模型，保留调用点语义即可。
    func maGridColumnAlignment(_ alignment: HorizontalAlignment) -> some View {
        self
    }
}

// MARK: - ViewThatFits(in: .horizontal) 的等价实现

/// 宽度上报用的 Preference。
struct MAWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

/// 两档自适应容器：可用宽度 ≥ breakpoint 用 `wide`，否则用 `compact`。
///
/// macOS 12 没有 `ViewThatFits`，这里改成「量一次容器宽度再二选一」：
/// 首次布局先按宽版渲染，量到宽度后立即切到正确分支，所以窄窗口上会有一帧宽版。
struct MAAdaptiveRow<Wide: View, Compact: View>: View {
    private let breakpoint: CGFloat
    private let wide: Wide
    private let compact: Compact
    @State private var measuredWidth: CGFloat = CGFloat.greatestFiniteMagnitude

    init(
        breakpoint: CGFloat,
        @ViewBuilder wide: () -> Wide,
        @ViewBuilder compact: () -> Compact
    ) {
        self.breakpoint = breakpoint
        self.wide = wide()
        self.compact = compact()
    }

    var body: some View {
        Group {
            if measuredWidth >= breakpoint {
                wide
            } else {
                compact
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: MAWidthKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(MAWidthKey.self) { newWidth in
            if newWidth > 0, abs(newWidth - measuredWidth) > 1 {
                measuredWidth = newWidth
            }
        }
    }
}

// MARK: - Gauge(value:) { } .gaugeStyle(.accessoryLinearCapacity) 的等价实现

/// 线性容量条，替代 macOS 13 的 `Gauge` + `.accessoryLinearCapacity`。
struct MAUsageBar: View {
    let fraction: Double
    let tint: Color

    private var clamped: Double { min(1, max(0, fraction)) }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(tint)
                    .frame(width: clamped > 0 ? max(3, proxy.size.width * CGFloat(clamped)) : 0)
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int((clamped * 100).rounded()))%"))
    }
}

// MARK: - onContinuousHover 的等价实现（本方法在 macOS 13/14 才有）

/// 与 SwiftUI `HoverPhase` 同名同形，调用处的 `switch phase { case .active(let p) … }` 不用改。
enum MAHoverPhase {
    case active(CGPoint)
    case ended
}

/// 用 `NSTrackingArea` 报告鼠标位置（左上角为原点的本地坐标，和 SwiftUI `.local` 一致）。
private struct MAHoverTracking: NSViewRepresentable {
    var onPhase: (MAHoverPhase) -> Void

    func makeNSView(context: Context) -> MAHoverTrackingView {
        let view = MAHoverTrackingView()
        view.onPhase = onPhase
        return view
    }

    func updateNSView(_ nsView: MAHoverTrackingView, context: Context) {
        nsView.onPhase = onPhase
    }
}

private final class MAHoverTrackingView: NSView {
    var onPhase: ((MAHoverPhase) -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    /// 不参与命中测试，点击/拖拽仍然交给 SwiftUI 的视图。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) { report(event) }
    override func mouseMoved(with event: NSEvent) { report(event) }
    override func mouseExited(with event: NSEvent) { onPhase?(.ended) }

    private func report(_ event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        onPhase?(.active(CGPoint(x: local.x, y: bounds.height - local.y)))
    }
}

extension View {
    /// `.onContinuousHover(coordinateSpace: .local) { … }` 的 macOS 12 版本。
    func maContinuousHover(_ action: @escaping (MAHoverPhase) -> Void) -> some View {
        overlay(MAHoverTracking(onPhase: action))
    }
}

// MARK: - Image(systemName:variableValue:) 的等价实现（13.0+）

/// `variableValue`（可变 SF Symbol）是 13.0 才有的初始化器，12 上退回同名静态符号。
struct MAVariableSymbol: View {
    let name: String
    let value: Double

    var body: some View {
        if #available(macOS 13.0, *) {
            Image(systemName: name, variableValue: value)
        } else {
            Image(systemName: name)
        }
    }
}

// MARK: - TextField(axis:) + lineLimit(2...4) 的等价实现（13.0+）

/// 多行输入框。13+ 用 `TextField(axis: .vertical)`，12 用透明 `NSTextView` 桥接。
struct MAMultilineTextField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        if #available(macOS 13.0, *) {
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(2...4)
        } else {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(Color.secondary)
                        .padding(.top, 2)
                        .padding(.leading, 1)
                        .allowsHitTesting(false)
                }
                MAPlainTextEditor(text: $text)
            }
            .frame(minHeight: 48)
        }
    }
}

private struct MAPlainTextEditor: NSViewRepresentable {
    @Binding var text: String

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            if text.wrappedValue != view.string { text.wrappedValue = view.string }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        if let textView = scroll.documentView as? NSTextView {
            textView.delegate = context.coordinator
            textView.isRichText = false
            textView.drawsBackground = false
            textView.font = NSFont.systemFont(ofSize: 12.5)
            textView.textColor = NSColor.labelColor
            textView.textContainerInset = NSSize(width: 0, height: 2)
            textView.autoresizingMask = [.width]
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.lineFragmentPadding = 0
            textView.string = text
        }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? NSTextView else { return }
        if textView.string != text { textView.string = text }
    }
}

// MARK: - openWindow（13.0+）的等价实现

/// macOS 12 上没有 `@Environment(\.openWindow)`，菜单栏「打开主窗口」改为直接激活已有窗口；
/// 窗口已被关掉时触发 AppKit 标准的新建窗口动作。
enum MAMainWindow {
    static func reveal() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return
        }
        _ = NSApp.sendAction(Selector(("newWindowForTab:")), to: nil, from: nil)
    }
}

/// 把 `openWindow(id:)` 或 12 上的替代实现装进 `DuoStatusBarController.openMainWindow`。
struct MAMainWindowOpenerInstaller: View {
    var body: some View {
        Group {
            if #available(macOS 13.0, *) {
                MAOpenWindowInstaller13()
            } else {
                Color.clear.onAppear {
                    DuoStatusBarController.shared.openMainWindow = { MAMainWindow.reveal() }
                }
            }
        }
        .frame(width: 0, height: 0)
    }
}

@available(macOS 13.0, *)
private struct MAOpenWindowInstaller13: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear.onAppear {
            DuoStatusBarController.shared.openMainWindow = { openWindow(id: "main") }
        }
    }
}
