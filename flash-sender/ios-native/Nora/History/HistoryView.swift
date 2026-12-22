import SwiftUI
import UIKit

struct HistoryView: View {
    @ObservedObject var model: SendModel
    @ObservedObject var tron: DeviceTronModel
    var onReuse: () -> Void
    @State private var search = ""
    @State private var status = "All"
    @State private var network = "All"

    var body: some View {
        NavigationStack {
            List {
                if !localRecords.isEmpty {
                    Section("TRON Mainnet") {
                        ForEach(localRecords) { entry in
                            DisclosureGroup {
                                AddressDetail(title: "Recipient", value: entry.recipient)
                                AddressDetail(title: "Transaction ID", value: entry.id)
                                if let fee = entry.fee, let display = ExactAmount.display(String(fee), decimals: 6) {
                                    Text("Actual network fee · \(display) TRX").font(.footnote)
                                }
                                if let url = URL(string: "https://tronscan.org/#/transaction/" + entry.id) {
                                    Link("Open in TRONSCAN", destination: url).frame(minHeight: 44)
                                }
                                if entry.state.outstanding {
                                    Button("Check status") { Task { await tron.check(id: entry.id) } }.disabled(tron.checkingStatus)
                                    if let issue = tron.issue { Text(issue).font(.footnote) }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(ExactAmount.display(entry.amount, decimals: entry.asset.decimals) ?? entry.amount) \(entry.asset.label)")
                                        .font(.headline.monospacedDigit())
                                    Text(entry.state.rawValue).font(.subheadline).foregroundStyle(NoraColor.muted)
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                }
                if let reference = model.unresolved, !model.records.contains(where: { $0.clientRef == reference }) {
                    Section {
                        Text(TransferError.ambiguous.localizedDescription)
                        Button("Check status") { Task { await model.refreshHistory() } }
                    }
                }
                ForEach(days, id: \.self) { day in
                    Section(day.formatted(date: .abbreviated, time: .omitted)) {
                        ForEach(filtered.filter { Calendar.current.isDate($0.submittedAt, inSameDayAs: day) }) { record in
                            NavigationLink {
                                RecordView(record: record, fixture: model.fixture) {
                                    model.reuse(record)
                                    onReuse()
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(record.amountDisplay) \(record.symbol)").font(.headline.monospacedDigit())
                                    Text(record.label).font(.subheadline).foregroundStyle(NoraColor.muted)
                                    Text(networkLabel(record)).font(.caption).foregroundStyle(NoraColor.muted)
                                }.padding(.vertical, 4)
                            }
                            .accessibilityIdentifier("history-" + record.status)
                        }
                    }
                }
                if filtered.isEmpty && localRecords.isEmpty && model.unresolved == nil {
                    ContentUnavailableView("No transfers", systemImage: "clock",
                                           description: Text("Transfers appear here after confirmation is requested."))
                }
            }
            .navigationTitle("History")
            .searchable(text: $search, prompt: "Recipient or transaction ID")
            .refreshable {
                async let backend: Void = model.refreshHistory()
                await tron.check()
                await backend
            }
            .toolbar {
                Menu("Filters", systemImage: "line.3.horizontal.decrease.circle") {
                    Picker("Status", selection: $status) {
                        ForEach(["All", "Pending", "Confirmed", "Failed"], id: \.self) { Text($0) }
                    }
                    Picker("Network", selection: $network) {
                        ForEach(["All"] + networks, id: \.self) { Text($0) }
                    }
                }
            }
        }
    }

    private var networks: [String] {
        var entries = Set(model.records.map(networkLabel))
        if !model.fixture && tron.attempts.contains(where: { $0.sender == tron.address }) {
            entries.insert("TRON Mainnet")
        }
        return entries.sorted()
    }

    private var localRecords: [DeviceTronAttempt] {
        guard !model.fixture, network == "All" || network == "TRON Mainnet" else { return [] }
        return tron.attempts.filter { entry in
            entry.sender == tron.address
                && (search.isEmpty || entry.recipient.localizedCaseInsensitiveContains(search)
                    || entry.id.localizedCaseInsensitiveContains(search))
                && (status == "All" || (status == "Pending" && entry.state.outstanding)
                    || (status == "Confirmed" && entry.state == .confirmed)
                    || (status == "Failed" && entry.state == .failed))
        }
    }

    private func networkLabel(_ record: Record) -> String {
        record.network.map { "\($0.name) · \($0.environment)" }
            ?? model.assets.first(where: { $0.network.chainId == record.chainId && record.chainId != nil })?.network.name
            ?? "Network unavailable"
    }

    private var filtered: [Record] {
        model.records.filter { record in
            let matchesSearch = search.isEmpty || record.toAddress.localizedCaseInsensitiveContains(search)
                || record.txHash?.localizedCaseInsensitiveContains(search) == true
            let matchesStatus = status == "All" || (status == "Confirmed" && record.verified)
                || (status == "Pending" && ["SIGNING", "BROADCASTING", "PENDING", "VERIFYING"].contains(record.status))
                || (status == "Failed" && ["FAILED", "REJECTED"].contains(record.status))
            return matchesSearch && matchesStatus && (network == "All" || networkLabel(record) == network)
        }
    }

    private var days: [Date] {
        Set(filtered.map { Calendar.current.startOfDay(for: $0.submittedAt) }).sorted(by: >)
    }
}

struct RecordView: View {
    let record: Record
    let fixture: Bool
    let useAgain: () -> Void
    @State private var fullShare = false
    @State private var accented = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = 38

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if fixture { EnvironmentBadge(text: "FIXTURE · NO FUNDS") }
                VStack(alignment: .leading, spacing: 12) {
                    if record.verified { NoraMark(size: 40).scaleEffect(accented ? 1.08 : 1) }
                    Text(record.label).font(.headline)
                    Text("\(record.amountDisplay) \(record.symbol)")
                        .font(.system(size: heroSize, weight: .semibold)).monospacedDigit()
                    if let network = record.network {
                        Text("\(network.name) · \(network.environment)").foregroundStyle(NoraColor.muted)
                    }
                    Text((record.confirmedAt ?? record.submittedAt).formatted()).foregroundStyle(NoraColor.muted)
                    AddressDetail(title: "From", value: record.fromAddress)
                    AddressDetail(title: "Recipient", value: record.toAddress)
                    if let contract = record.contractAddress { AddressDetail(title: "Contract", value: contract) }
                    if let hash = record.txHash { AddressDetail(title: "Transaction ID", value: hash) }
                    if let fee = record.feeRaw {
                        if record.network?.isTron == true, let formatted = ExactAmount.display(fee, decimals: 6) {
                            Text("Fee charged · \(formatted) TRX").monospacedDigit()
                        } else {
                            Text("Fee charged · \(fee) base units").monospacedDigit()
                        }
                    } else if ["FAILED", "REJECTED"].contains(record.status) {
                        Text("Fee charged is unavailable.")
                    }
                    if let explorer = explorer { Link("Open in explorer", destination: explorer) }
                }.noraCard()
                if record.verified {
                    Toggle("Include full recipient in shared receipt", isOn: $fullShare)
                    ShareLink(item: details, subject: Text("Nora Flash Sender"), message: Text("Confirmed transfer")) {
                        Label("Share confirmed receipt", systemImage: "square.and.arrow.up")
                            .frame(minHeight: 44)
                    }
                } else {
                    Button("Copy status details") { UIPasteboard.general.string = details }
                        .frame(minHeight: 44)
                }
                Button("Use again", action: useAgain).frame(minHeight: 44)
            }.frame(maxWidth: 560).padding(20).frame(maxWidth: .infinity)
        }
        .background(NoraColor.canvas)
        .navigationTitle(record.verified ? "Nora receipt" : "Transfer details")
        .task {
            guard record.verified, !reduceMotion, !accented else { return }
            withAnimation(.easeOut(duration: 0.16)) { accented = true }
            try? await Task.sleep(for: .milliseconds(160))
            withAnimation(.easeIn(duration: 0.16)) { accented = false }
        }
    }

    private var explorer: URL? {
        guard !fixture, let url = record.explorerUrl, url.scheme == "https", url.user == nil,
              url.password == nil, let hash = record.txHash else { return nil }
        if let network = record.network, network.isTron {
            guard network.key == "tron-shasta", network.isTestnet,
                  url.host == "shasta.tronscan.org", url.fragment == "/transaction/" + hash else { return nil }
        } else if url.lastPathComponent != hash { return nil }
        return url
    }

    private var details: String {
        let address = record.toAddress
        let recipient = fullShare ? address : "\(address.prefix(8))…\(address.suffix(6))"
        return [fixture ? "FIXTURE · NO FUNDS" : nil, record.label, "\(record.amountDisplay) \(record.symbol)",
                record.network.map { "\($0.name) · \($0.environment)" }, "Recipient \(recipient)",
                record.txHash, (record.confirmedAt ?? record.submittedAt).formatted(),
                explorer?.absoluteString, "Nora Flash Sender"].compactMap { $0 }.joined(separator: "\n")
    }
}
