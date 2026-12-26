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
