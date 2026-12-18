import RippleCore
import SwiftUI

struct SidebarView: View {
    @Environment(\.openSettings) private var openSettings
    @Bindable var store: TorrentStore

    var body: some View {
        List(selection: $store.sidebarDestination) {
            Label("Search", systemImage: "magnifyingglass")
                .symbolRenderingMode(.monochrome)
                .tag(SidebarDestination.search)

            Section("Transfers") {
                ForEach(TorrentFilter.allCases) { filter in
                    HStack(spacing: 8) {
                        Label(filter.title, systemImage: filter.symbolName)
                            .symbolRenderingMode(.monochrome)
                        Spacer()
                        let count = filter.count(in: store.torrents)
                        if count > 0 || filter == .all {
                            Text("\(count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tag(SidebarDestination.filter(filter))
                }
            }

            Section("Session Stats") {
                LabeledContent {
                    Text("\(store.overview.activePeers)")
                        .font(.callout.monospacedDigit())
                } label: {
                    Label("Active Peers", systemImage: "network")
                        .symbolRenderingMode(.monochrome)
                }

                LabeledContent {
                    Text(RippleFormatters.bytes(store.overview.fetchedBytes))
                        .font(.callout.monospacedDigit())
                } label: {
                    Label("Session Downloaded", systemImage: "arrow.down.to.line")
                        .symbolRenderingMode(.monochrome)
                }

                LabeledContent {
                    Text(RippleFormatters.bytes(store.overview.uploadedBytes))
                        .font(.callout.monospacedDigit())
                } label: {
                    Label("Session Uploaded", systemImage: "arrow.up.to.line")
                        .symbolRenderingMode(.monochrome)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Ripple")
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider()
                    .opacity(0.35)

                HStack(spacing: 8) {
                    Button {
                        openSettings()
                    } label: {
                        SidebarFooterIconSurface(systemImage: "gearshape")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(RippleL10n.string("Settings (⌘,)"))
                    .help("Settings (⌘,)")

                    Menu {
                        Button("Unlimited Download") {
                            store.setRateLimits(
                                downloadLimitBps: nil,
                                uploadLimitBps: store.overview.uploadLimitBps
                            )
                        }
                        Button("Limit Download to 5 MiB/s") {
                            store.setRateLimits(
                                downloadLimitBps: 5 * 1024 * 1024,
                                uploadLimitBps: store.overview.uploadLimitBps
                            )
                        }
                        Button("Limit Download to 20 MiB/s") {
                            store.setRateLimits(
                                downloadLimitBps: 20 * 1024 * 1024,
                                uploadLimitBps: store.overview.uploadLimitBps
                            )
                        }
                        Divider()
                        Button("Unlimited Upload") {
                            store.setRateLimits(
                                downloadLimitBps: store.overview.downloadLimitBps,
                                uploadLimitBps: nil
                            )
                        }
                        Button("Limit Upload to 2 MiB/s") {
                            store.setRateLimits(
                                downloadLimitBps: store.overview.downloadLimitBps,
                                uploadLimitBps: 2 * 1024 * 1024
                            )
                        }
                    } label: {
                        SidebarFooterIconSurface(
                            systemImage: hasRateLimit ? "speedometer" : "gauge.with.dots.needle.67percent",
                            isActive: hasRateLimit
                        )
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(RippleL10n.string("Global Rate Limits"))
                    .help("Global Rate Limits")

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
        }
    }

    private var hasRateLimit: Bool {
        store.overview.downloadLimitBps != nil || store.overview.uploadLimitBps != nil
    }
}

private struct SidebarFooterIconSurface: View {
    let systemImage: String
    var isActive: Bool = false

    @State private var isHovered = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 16, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(isActive ? Color.accentColor : Color.primary)
            .frame(width: 36, height: 36)
            .background(
                Circle()
                    .fill(hoverFill)
            )
            .contentShape(Circle())
            .onHover { hovering in
                isHovered = hovering
            }
    }

    private var hoverFill: Color {
        if isHovered {
            return Color.primary.opacity(0.09)
        }
        if isActive {
            return Color.accentColor.opacity(0.14)
        }
        return .clear
    }
}
