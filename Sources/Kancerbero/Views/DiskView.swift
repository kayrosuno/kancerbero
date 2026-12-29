import SwiftUI
import KancerberoCore

struct DiskView: View {
    @Binding var tab: DiskTab
    @Environment(DiskModel.self) private var disk
    @AppStorage(KBPreferences.tabAnimationsKey)
    private var tabAnimations = KBPreferences.tabAnimationsDefault
    @AppStorage(KBPreferences.diskUnitSystemKey)
    private var storedUnitSystem = KBPreferences.diskUnitSystemDefault
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var unitSystem: KBByteUnitSystem {
        KBByteUnitSystem.fromCommandLine()
            ?? KBByteUnitSystem(rawValue: storedUnitSystem)
            ?? .decimal
    }

    private var unitSystemBinding: Binding<KBByteUnitSystem> {
        Binding(
            get: { unitSystem },
            set: { storedUnitSystem = $0.rawValue }
        )
    }

    private var pillAnimation: Animation? {
        KBPreferences.tabAnimation(stored: tabAnimations,
                                   reduceMotion: reduceMotion,
                                   duration: 0.28)
    }

    private var tabTransition: AnyTransition {
        KBPreferences.enabled(stored: tabAnimations, reduceMotion: reduceMotion)
            ? .opacity
            : .identity
    }

    var body: some View {
        @Bindable var disk = disk
        VStack(spacing: 14) {
            CollapsibleSectionHeader(
                section: .disk,
                title: "Disk",
                subtitle: "Volumes, filesystems, analysis and disk I/O"
            )

            HStack(spacing: 12) {
                PillTabBar(selection: $tab, selectionAnimation: pillAnimation)

                if tab == .volumes, let inventory = disk.inventory {
                    SectionStatsStrip(
                        accent: AppSection.disk.tint,
                        stats: [
                            SectionStat(id: "disks",
                                        value: inventory.items.count,
                                        title: "Disks",
                                        systemImage: "internaldrive.fill",
                                        tint: AppSection.disk.tint),
                            SectionStat(id: "mounted",
                                        value: inventory.mountedVolumes.count,
                                        title: "Physical volumes",
                                        systemImage: "externaldrive.fill",
                                        tint: Color(red: 0.20, green: 0.70, blue: 0.62))
                        ]
                    )
                    .transition(.opacity)
                } else if tab == .filesystems {
                    SectionStatsStrip(
                        accent: AppSection.disk.tint,
                        stats: [
                            SectionStat(id: "mounted",
                                        value: disk.filesystemSnapshot?.filesystems.count ?? 0,
                                        title: "Filesystems mounted",
                                        systemImage: "externaldrive.fill",
                                        tint: Color(red: 0.20, green: 0.70, blue: 0.62))
                        ]
                    )
                    .transition(.opacity)
                }

                Spacer()
                if let label = contextLabel {
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }

                GraphModeSelector(
                    mode: unitSystemBinding,
                    accessibilityLabel: "Disk size units",
                    help: "Show disk and file sizes in decimal (KB) or binary (KiB) units",
                    legacyWidth: 150,
                    compact: true)
            }

            Group {
                switch tab {
                case .volumes:
                    DiskVolumesView { path in
                        withAnimation(pillAnimation) {
                            tab = .analyzer
                        }
#if APP_STORE
                        // A raw mount point has no sandbox scope. The Analyzer
                        // asks for a folder with NSOpenPanel instead.
                        _ = path
#else
                        Task { await disk.startScan(path: path) }
#endif
                    }
                case .filesystems:
                    FilesystemView()
                case .analyzer:
                    DiskAnalyzerView()
                case .io:
                    DiskIOView()
                }
            }
            .id(tab)
            .environment(\.byteUnitSystem, unitSystem)
            .transition(tabTransition)
        }
        .padding(.horizontal, KBTheme.contentPadding)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task {
            await disk.refreshInventory()
            await disk.refreshFilesystems()
            if disk.consumeAutoScan() {
                await disk.startScan()
            }
        }
        .sheet(item: $disk.unlockRequest) { request in
            VolumeUnlockSheet(request: request)
                .environment(disk)
        }
        .sheet(item: $disk.operationDialog) { _ in
            // Reads the live dialog so progress and outcome share one sheet.
            DiskOperationSheet()
                .environment(disk)
        }
    }

    private var contextLabel: String? {
        switch tab {
        case .volumes:
            return nil
        case .filesystems:
            return nil
        case .analyzer:
            if disk.isScanning {
                if let live = disk.liveSnapshot {
                    return String(
                        localized: "\(KBFormat.bytes(live.root.allocatedBytes, units: unitSystem)) · \(KBFormat.compactCount(live.root.fileCount)) files",
                        comment: "Disk analyzer summary")
                }
                return String(localized: "Scanning…", comment: "Disk analyzer summary")
            }
            if let node = disk.currentNode {
                return String(
                    localized: "\(KBFormat.bytes(node.allocatedBytes, units: unitSystem)) · \(KBFormat.compactCount(node.fileCount)) files",
                    comment: "Disk analyzer summary")
            }
            return String(localized: "Not scanned", comment: "Disk analyzer summary")
        case .io:
            return nil
        }
    }
}
