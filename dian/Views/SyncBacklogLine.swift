import SwiftUI

/// "2 changes aren't in iCloud yet": shown only while something written on
/// this device is still waiting to leave it (`SyncBacklog` decides). Tapping
/// it runs Sync now. Absent means everything written here is in iCloud.
/// On the iPhone it sits under Today's week strip; on the Mac, at the foot
/// of the sidebar.
struct SyncBacklogLine: View {
    @Environment(CloudSyncStatus.self) private var sync
    /// Applied only when the line shows, so it takes no room otherwise.
    var insets = EdgeInsets()

    var body: some View {
        // The clock only runs while something is queued.
        if sync.pendingChangeCount > 0 {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                if SyncBacklog.shows(pending: sync.pendingChangeCount,
                                     waitingSince: sync.waitingSince,
                                     blocker: sync.backlogBlocker,
                                     now: context.date) {
                    line
                }
            }
        }
    }

    private var line: some View {
        Button {
            Haptics.tap()
            sync.requestSync()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "icloud.slash")
                VStack(alignment: .leading, spacing: 2) {
                    Text(SyncBacklog.headline(pending: sync.pendingChangeCount))
                        .foregroundStyle(Theme.accent)
                    Text(SyncBacklog.detail(sync.backlogBlocker))
                        .foregroundStyle(Theme.faintInk)
                        .font(Theme.label(.caption2))
                }
                Spacer(minLength: 0)
            }
            .font(Theme.label(.caption))
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .padding(insets)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("sends them now")
    }
}
