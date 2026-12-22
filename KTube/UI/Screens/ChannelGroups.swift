import SwiftUI

/** "All", the groups, and a + for a new one, over the subscriptions feed. Holding a group edits or deletes it. */
struct GroupChips: View {
    let selected: String?
    @Binding var editing: GroupEdit?
    @Binding var deleting: ChannelGroup?
    let pick: (String?) -> Void

    var body: some View {
        let groups = AppModel.shared.library.groups
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !groups.isEmpty {
                        Button { pick(nil) } label: { ChipLabel(title: "All", on: selected == nil) }
                            .buttonStyle(PressScaleStyle())
                    }
                    ForEach(groups) { group in
                        Button { pick(group.id) } label: { ChipLabel(title: group.name, on: selected == group.id) }
                            .buttonStyle(PressScaleStyle())
                            .contextMenu {
                                Button { editing = GroupEdit(group: group) } label: { Label("Edit Group", systemImage: "pencil") }
                                Button(role: .destructive) { deleting = group } label: { Label("Delete Group", systemImage: "trash") }
                            }
                            .accessibilityAddTraits(selected == group.id ? .isSelected : [])
                    }
                    Button { editing = GroupEdit() } label: { ChipLabel(title: groups.isEmpty ? "New group" : nil, icon: "plus") }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityLabel("New group")
                }
                .padding(.horizontal, 16)
            }
            .onAppear { if let selected { proxy.scrollTo(selected, anchor: .center) } }
        }
        .padding(.vertical, 8)
    }
}

extension View {
    /** Asks before a group is deleted. */
    func confirmsGroupDeletion(_ group: Binding<ChannelGroup?>, done: @escaping () -> Void = {}) -> some View {
        confirmationDialog(
            "Delete this group?",
            isPresented: Binding(get: { group.wrappedValue != nil }, set: { if !$0 { group.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: group.wrappedValue
        ) { target in
            Button("Delete Group", role: .destructive) {
                AppModel.shared.library.deleteGroup(target.id)
                done()
            }
        } message: { target in
            Text("“\(target.name)” goes. You stay subscribed to its channels.")
        }
    }
}

/** A new group, or an existing one: its name and which of the subscriptions are in it. */
struct GroupEditor: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    /** nil makes a new one. */
    let group: ChannelGroup?
    var onSave: (ChannelGroup) -> Void = { _ in }
    @State private var name: String
    @State private var picked: Set<String>
    @State private var query = ""
    @State private var deleting: ChannelGroup?
    @FocusState private var naming: Bool

    init(group: ChannelGroup?, onSave: @escaping (ChannelGroup) -> Void = { _ in }) {
        self.group = group
        self.onSave = onSave
        _name = State(initialValue: group?.name ?? "")
        _picked = State(initialValue: Set(group?.channels.map(\.id) ?? []))
    }

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let channels = model.subscriptions
        let cleaned = ChannelGroup.cleanName(name)
        let taken = ChannelGroup.isTaken(cleaned, in: model.library.groups, except: group?.id)
        let count = channels.filter { picked.contains($0.id) }.count
        VStack(spacing: 0) {
            SheetHeader(title: group == nil ? "New group" : "Edit group", subtitle: count == 0 ? nil : channelCount(count))
            List {
                Section {
                    TextField("Name, like Music or Tech", text: $name)
                        .focused($naming)
                        .submitLabel(.done)
                } footer: {
                    if taken { Text("You already have a group called “\(cleaned)”.").foregroundStyle(c.danger) }
                }
                .listRowBackground(c.elevated)
                Section {
                    if channels.isEmpty {
                        if model.account.isSignedIn, !model.account.subscriptionsLoaded {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("Subscribe to channels first, then pick them here.")
                                .font(KFont.bodyMedium)
                                .foregroundStyle(c.ink3)
                        }
                    } else {
                        if channels.count > 8 {
                            HStack(spacing: 10) {
                                Image(systemName: "magnifyingglass").foregroundStyle(c.ink3)
                                TextField("Find a channel", text: $query)
                                    .autocorrectionDisabled()
                                    .submitLabel(.done)
                            }
                        }
                        ForEach(listed(channels)) { channel in
                            row(channel)
                        }
                    }
                } header: {
                    Text("Channels")
                } footer: {
                    Text("Groups stay on this phone. YouTube doesn't have them.")
                }
                .listRowBackground(c.elevated)
                if let group {
                    Section {
                        Button("Delete Group", role: .destructive) { deleting = group }
                    }
                    .listRowBackground(c.elevated)
                }
            }
            .tint(c.accent)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            WideButton(title: "Save", icon: "checkmark", prominent: true, enabled: !cleaned.isEmpty && !taken) {
                save(cleaned, from: channels)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(c.background)
        }
        .background(c.background)
        .confirmsGroupDeletion($deleting) { dismiss() }
        .task {
            if model.account.isSignedIn { await model.account.loadSubscriptions() }
        }
        .onAppear { if group == nil { naming = true } }
    }

    /** The group's own channels first (as they were when it was opened, so rows don't move while picking), then the rest. */
    private func listed(_ channels: [ChannelItem]) -> [ChannelItem] {
        let words = query.trimmingCharacters(in: .whitespaces)
        let found = words.isEmpty ? channels : channels.filter { $0.title.localizedStandardContains(words) || ($0.handle ?? "").localizedStandardContains(words) }
        guard let group else { return found }
        return found.filter { group.contains($0.id) } + found.filter { !group.contains($0.id) }
    }

    private func row(_ channel: ChannelItem) -> some View {
        let c = theme.colors
        let on = picked.contains(channel.id)
        let others = AppModel.shared.library.groups.filter { $0.id != group?.id && $0.contains(channel.id) }.map(\.name)
        return Button {
            Haptics.select()
            if on { picked.remove(channel.id) } else { picked.insert(channel.id) }
        } label: {
            HStack(spacing: 12) {
                Avatar(url: channel.avatar, name: channel.title, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.title).font(KFont.bodyMedium).foregroundStyle(c.ink).lineLimit(1)
                    if !others.isEmpty {
                        Text("In \(others.joined(separator: ", "))").font(KFont.labelSmall).foregroundStyle(c.ink3).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                CheckMark(on: on)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func save(_ name: String, from channels: [ChannelItem]) {
        var saved = group ?? ChannelGroup(name: name)
        saved.name = name
        saved.pick(picked, from: channels)
        AppModel.shared.library.saveGroup(saved)
        onSave(saved)
        dismiss()
    }
}

private struct CheckMark: View {
    @Environment(\.theme) private var theme
    let on: Bool

    var body: some View {
        Image(systemName: on ? "checkmark.square.fill" : "square")
            .font(.system(size: 20))
            .foregroundStyle(on ? theme.colors.accent : theme.colors.ink3)
    }
}

private func channelCount(_ count: Int) -> String {
    count == 1 ? "1 channel" : "\(count) channels"
}

/** Which groups a channel is in, from its page or its row in the channels list. */
struct ChannelGroupsSheet: View {
    @Environment(\.theme) private var theme
    let channel: ChannelItem
    @State private var creating = false
    @State private var name = ""
    @FocusState private var naming: Bool

    var body: some View {
        let c = theme.colors
        let library = AppModel.shared.library
        let cleaned = ChannelGroup.cleanName(name)
        let taken = ChannelGroup.isTaken(cleaned, in: library.groups)
        VStack(spacing: 0) {
            SheetHeader(title: "Groups", subtitle: channel.title)
            List {
                Section {
                    ForEach(library.groups) { group in
                        let on = group.contains(channel.id)
                        Button {
                            Haptics.select()
                            var changed = group
                            changed.set(channel, !on)
                            library.saveGroup(changed)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(c.accent)
                                    .frame(width: 26)
                                Text(group.name).font(KFont.bodyMedium).foregroundStyle(c.ink).lineLimit(1)
                                Spacer(minLength: 0)
                                CheckMark(on: on)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    if creating || library.groups.isEmpty {
                        TextField("Name, like Music or Tech", text: $name)
                            .focused($naming)
                            .submitLabel(.done)
                            .onSubmit { create(cleaned, taken: taken) }
                        Button("Create and add") { create(cleaned, taken: taken) }
                            .disabled(cleaned.isEmpty || taken)
                    } else {
                        Button {
                            creating = true
                            naming = true
                        } label: { Label("New group", systemImage: "plus") }
                    }
                } footer: {
                    if taken {
                        Text("You already have a group called “\(cleaned)”.").foregroundStyle(c.danger)
                    } else {
                        Text("Each group has its own feed under Subscriptions. Groups stay on this phone.")
                    }
                }
                .listRowBackground(c.elevated)
            }
            .tint(c.accent)
            .scrollContentBackground(.hidden)
        }
        .background(c.background)
    }

    private func create(_ name: String, taken: Bool) {
        guard !name.isEmpty, !taken else { return }
        AppModel.shared.library.saveGroup(ChannelGroup(name: name, channels: [channel]))
        Haptics.success()
        self.name = ""
        creating = false
    }
}

/** Beside Subscribe on a channel's page, once subscribed: the group it's in, or the way to put it in one. */
struct ChannelGroupsButton: View {
    @Environment(\.theme) private var theme
    let channel: ChannelItem
    @State private var open = false

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        if model.isSubscribed(channel.id) {
            let names = model.library.groups.filter { $0.contains(channel.id) }.map(\.name)
            let title: String = names.isEmpty ? "Add to group" : (names.count == 1 ? names[0] : "\(names.count) groups")
            Button { open = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: names.isEmpty ? "folder.badge.plus" : "folder.fill").font(.system(size: 13, weight: .semibold))
                    Text(title).lineLimit(1)
                }
                .font(KFont.labelLarge)
                .foregroundStyle(c.ink)
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(Capsule().fill(c.glassStrong))
            }
            .buttonStyle(PressScaleStyle())
            .sheet(isPresented: $open) {
                ChannelGroupsSheet(channel: channel)
                    .environment(\.theme, theme)
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

/** A group in the channels list: its channels' pictures, its name and how many there are. */
struct GroupRow: View {
    @Environment(\.theme) private var theme
    let group: ChannelGroup

    var body: some View {
        let c = theme.colors
        let channels = AppModel.shared.channels(in: group)
        Button { AppModel.shared.open(.channelGroup(group.id)) } label: {
            HStack(spacing: 14) {
                ZStack(alignment: .leading) {
                    if channels.isEmpty {
                        Image(systemName: "folder")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(c.ink3)
                            .frame(width: 64)
                    }
                    ForEach(Array(channels.prefix(3).enumerated()), id: \.element.id) { index, channel in
                        Avatar(url: channel.avatar, name: channel.title, size: 36)
                            .padding(2)
                            .background(Circle().fill(c.background))
                            .offset(x: CGFloat(index) * 12)
                            .zIndex(Double(-index))
                    }
                }
                .frame(width: 64, height: 44, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.name).font(KFont.titleSmall).foregroundStyle(c.ink).lineLimit(1)
                    Text(channels.isEmpty ? "No channels" : channelCount(channels.count)).font(KFont.labelSmall).foregroundStyle(c.ink3)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(c.ink4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
