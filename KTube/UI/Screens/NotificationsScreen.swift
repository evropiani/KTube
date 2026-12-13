import SwiftUI

/** The bell's notifications: new uploads, replies and mentions, as on youtube.com. */
struct NotificationsScreen: View {
    @Environment(\.theme) private var theme
    @State private var items: [NotificationItem] = []
    @State private var continuation: String?
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        let c = theme.colors
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if loading && items.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 100)
                } else if let error, items.isEmpty {
                    ErrorState(message: error) { Task { await load() } }.padding(.top, 80)
                } else if items.isEmpty {
                    EmptyState(icon: "bell", title: "No notifications", message: "New videos from channels you get notified about show up here.")
                        .padding(.top, 80)
                }
                ForEach(items) { item in
                    Button { open(item) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Circle().fill(item.read ? Color.clear : c.accent).frame(width: 6, height: 6).padding(.top, 16)
                            Avatar(url: item.avatar, name: item.text, size: 40)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.text).font(KFont.bodyMedium).foregroundStyle(c.ink).lineLimit(3)
                                if let time = item.time { Text(time).font(KFont.labelSmall).foregroundStyle(c.ink3) }
                            }
                            Spacer(minLength: 0)
                            if let thumbnail = item.thumbnail {
                                RemoteImage(url: thumbnail, pixelSize: 240)
                                    .frame(width: 96, height: 54)
                                    .background(c.glassStrong)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if continuation != nil {
                    ProgressView().frame(maxWidth: .infinity).padding(20)
                        .task(id: items.count) { await more() }
                }
            }
            .padding(.bottom, 30)
        }
        .background(c.background)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        // In a task of its own, so redrawing the list doesn't cancel the load.
        .refreshable { await Task { await load() }.value }
        .task { if items.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            let page = try await AppModel.shared.api.notifications()
            items = page.items
            continuation = page.continuation
            AppModel.shared.account.markNotificationsSeen()
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func more() async {
        guard let token = continuation else { return }
        guard let page = try? await AppModel.shared.api.notificationsContinuation(token) else {
            continuation = nil
            return
        }
        let seen = Set(items.map(\.id))
        items += page.items.filter { !seen.contains($0.id) }
        continuation = page.continuation == token ? nil : page.continuation
    }

    private func open(_ item: NotificationItem) {
        if let id = item.videoId {
            AppModel.shared.play(VideoItem(id: id, title: ""))
        } else if let channel = item.channelId {
            AppModel.shared.openChannel(channel)
        }
    }
}

/** The bell at the top, with the number of new notifications (signed in). */
struct NotificationsButton: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let account = AppModel.shared.account
        if account.isSignedIn {
            Button { AppModel.shared.ui.push(.notifications) } label: {
                Image(systemName: "bell")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(theme.colors.ink)
                    .frame(width: 34, height: 34)
                    .overlay(alignment: .topTrailing) {
                        if account.unseenNotifications > 0 {
                            Text(account.unseenNotifications > 9 ? "9+" : "\(account.unseenNotifications)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(Capsule().fill(Color(argb: 0xE5322D)))
                        }
                    }
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(account.unseenNotifications > 0 ? "Notifications, \(account.unseenNotifications) new" : "Notifications")
        }
    }
}

/** The account's channels (its own and brand accounts); the one picked is who KTube acts as. */
struct SwitchChannelSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [AccountChoice]?
    @State private var error: String?
    @State private var switching: String?

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            SheetHeader(title: "Switch channel")
            List {
                if let choices {
                    ForEach(choices) { choice in
                        Button { pick(choice) } label: {
                            HStack(spacing: 12) {
                                Avatar(url: choice.avatar, name: choice.name, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(choice.name).font(KFont.bodyMedium).foregroundStyle(c.ink)
                                    if let handle = choice.handle { Text(handle).font(KFont.labelSmall).foregroundStyle(c.ink3) }
                                }
                                Spacer()
                                if switching == choice.id {
                                    ProgressView()
                                } else if choice.selected {
                                    Image(systemName: "checkmark").foregroundStyle(c.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else if let error {
                    Text(error).font(KFont.labelMedium).foregroundStyle(c.ink3)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .background(c.background)
        .task {
            do {
                choices = try await AppModel.shared.api.accountChoices()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func pick(_ choice: AccountChoice) {
        guard !choice.selected else { return dismiss() }
        switching = choice.id
        Task {
            await AppModel.shared.account.switchChannel(pageId: choice.pageId)
            AppModel.shared.messages.show("You're \(choice.name) on YouTube now.")
            dismiss()
        }
    }
}
