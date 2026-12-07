import GozarCore
import SwiftUI

struct GroupsManagerSheet: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var newGroupName = ""
    @State private var newDomain = ""
    @State private var search = ""

    private var selectedGroup: DomainGroup? {
        app.groups.first(where: { $0.id == selectedID }) ?? app.groups.first
    }

    var body: some View {
        SheetSurface {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    SheetHeading(L.manageGroups, symbol: "square.stack.3d.up.fill")
                    Spacer()
                    Button(L.cancel, systemImage: "xmark") { dismiss() }
                        .buttonStyle(GozarButtonStyle())
                        .labelStyle(.iconOnly)
                        .keyboardShortcut(.cancelAction)
                }

                // Group switcher pills + new group creation
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(app.groups) { group in
                            let active = selectedGroup?.id == group.id
                            Button {
                                selectedID = group.id
                                newDomain = ""
                                search = ""
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: group.symbol)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(group.name)
                                        .font(Theme.type(.callout, .semibold))
                                    Text(verbatim: "\(group.domains.count)")
                                        .font(.system(.caption2, design: .monospaced))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(active ? .white.opacity(0.22) : .white.opacity(0.08), in: Capsule())
                                }
                                .foregroundStyle(active ? .white : .primary)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(
                                    active ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.hex(0x18181E)),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule()
                                        .strokeBorder(active ? .white.opacity(0.22) : .white.opacity(0.08))
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }

                HStack(spacing: 8) {
                    TextEntry(title: L.newGroup, text: $newGroupName, placeholder: L.groupName, technical: false, snapshot: app.snapshot, icon: "folder.badge.plus")
                        .onSubmit(addGroup)
                    Button(L.newGroup, systemImage: "plus", action: addGroup)
                        .buttonStyle(GozarButtonStyle(prominent: true))
                        .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let group = selectedGroup {
                    groupEditor(group)
                }
            }
        }
        .frame(minWidth: 380, idealWidth: 560, maxWidth: 640, minHeight: 500, idealHeight: 560)
        .onAppear {
            if selectedID == nil { selectedID = app.groups.first?.id }
        }
    }

    @ViewBuilder
    private func groupEditor(_ group: DomainGroup) -> some View {
        let filteredDomains = search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? group.domains
            : group.domains.filter { $0.localizedCaseInsensitiveContains(search.trimmingCharacters(in: .whitespacesAndNewlines)) }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if !group.isBuiltIn {
                    Menu {
                        ForEach(DomainGroup.availableSymbols, id: \.self) { symbol in
                            Button {
                                var updated = group
                                updated.symbol = symbol
                                app.updateGroup(updated)
                            } label: {
                                Label(symbol, systemImage: symbol)
                            }
                        }
                    } label: {
                        Image(systemName: group.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.vpn)
                            .frame(width: 34, height: 34)
                            .background(Theme.vpn.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                } else {
                    Image(systemName: group.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.vpn)
                        .frame(width: 34, height: 34)
                        .background(Theme.vpn.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(group.name).font(Theme.type(.headline, .bold))
                        if group.isBuiltIn {
                            Text(L.builtIn)
                                .font(Theme.type(.caption2, .semibold))
                                .foregroundStyle(Theme.vpn)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Theme.vpn.opacity(0.15), in: Capsule())
                        }
                    }
                    Text(L.domainCount(group.domains.count))
                        .font(Theme.type(.caption))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if !app.rules.isEmpty && !app.snapshot {
                    Menu {
                        ForEach(app.rules, id: \.name) { rule in
                            Button {
                                app.addGroup(group, toRule: rule)
                            } label: {
                                Label(rule.name, systemImage: Theme.symbol(rule.route))
                            }
                        }
                    } label: {
                        Label(L.addToRule, systemImage: "arrow.triangle.branch")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(group.domains.isEmpty || app.working)
                }

                if group.isBuiltIn {
                    Button(L.resetGroup, systemImage: "arrow.counterclockwise") {
                        app.resetBuiltInGroup(id: group.id)
                    }
                    .buttonStyle(GozarButtonStyle())
                    .labelStyle(.iconOnly)
                    .help(L.resetGroup)
                } else {
                    Button(L.deleteGroup, systemImage: "trash") {
                        app.deleteGroup(id: group.id)
                        selectedID = app.groups.first?.id
                    }
                    .buttonStyle(GozarButtonStyle())
                    .labelStyle(.iconOnly)
                    .help(L.deleteGroup)
                }
            }

            HStack(spacing: 8) {
                TextEntry(title: L.addDomain, text: $newDomain, placeholder: "example.com, 1.2.3.0/24", snapshot: app.snapshot, icon: "plus.circle")
                    .onSubmit { addDomains(to: group) }
                Button(L.add, systemImage: "plus") { addDomains(to: group) }
                    .buttonStyle(GozarButtonStyle(prominent: true))
                    .disabled(newDomain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if group.domains.count > 10 {
                TextEntry(title: L.searchHost, text: $search, placeholder: L.searchHost, snapshot: app.snapshot, icon: "magnifyingglass")
            }

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 6)], spacing: 6) {
                    ForEach(filteredDomains, id: \.self) { domain in
                        HStack(spacing: 6) {
                            Technical(domain, font: .caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                            Button {
                                var updated = group
                                updated.domains.removeAll { $0 == domain }
                                app.updateGroup(updated)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(L.remove(domain))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.hex(0x131318), in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08)) }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(14)
        .background(Theme.hex(0x16161C), in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.08)) }
    }

    private func addGroup() {
        let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let created = app.createGroup(name: name)
        selectedID = created.id
        newGroupName = ""
    }

    private func addDomains(to group: DomainGroup) {
        let items = newDomain
            .split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "،" })
            .map(String.init)
        guard !items.isEmpty else { return }
        var updated = group
        updated.domains.append(contentsOf: items)
        app.updateGroup(updated)
        newDomain = ""
    }
}
