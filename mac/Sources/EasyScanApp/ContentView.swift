// The window layout: same steps as the Windows version, top to bottom.
//   1. Choose glass or feeder, and colors.  2. Scan.  3. Check the pages.  4. Name and save.
import SwiftUI
import EasyScanCore

struct ContentView: View {
    @StateObject private var model = ScanModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "printer")
                Text(model.scannerName)
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            options

            HStack(spacing: 8) {
                if model.busy { ProgressView().controlSize(.small) }
                Text(model.status)
                    .foregroundColor(model.statusIsError ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.lastSaved.isEmpty {
                    Button("Show in Finder", action: model.showSaved).buttonStyle(.link)
                }
            }

            pagesArea

            HStack {
                Button { model.rotateSelected() } label: { Label("Rotate", systemImage: "rotate.right") }
                    .disabled(model.selection == nil || model.busy)
                Button { model.removeSelected() } label: { Label("Remove", systemImage: "trash") }
                    .disabled(model.selection == nil || model.busy)
                Spacer()
                Button("Start over", action: model.startOver)
                    .disabled(model.pages.isEmpty || model.busy)
            }

            Divider()

            HStack(spacing: 10) {
                Text("File name")
                TextField("Scan date and time", text: $model.fileName)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 300)
                Spacer()
                Group {
                    Button("Save as pictures") { model.save(asPDF: false) }
                    Button("Save as PDF") { model.save(asPDF: true) }
                        .buttonStyle(.borderedProminent)
                }
                .disabled(model.pages.isEmpty || model.busy)
            }

            HStack(spacing: 6) {
                Text("Saving to").foregroundStyle(.secondary)
                Text(model.folderDisplay).lineLimit(1).truncationMode(.middle)
                Button("Open folder", action: model.openFolder).buttonStyle(.link)
                Button("Change…", action: model.chooseFolder).buttonStyle(.link)
            }
            .font(.callout)
        }
        .padding(20)
        .frame(minWidth: 700, minHeight: 620)
    }

    private var options: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Scan from").font(.headline)
                Picker("Scan from", selection: $model.source) {
                    Text("Glass (one page)").tag(ScanSource.glass)
                    Text("Document feeder (several pages)").tag(ScanSource.feeder)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Toggle("Both sides", isOn: $model.bothSides)
                    .disabled(model.source != .feeder)
                    .padding(.leading, 20)
            }
            .disabled(model.busy)

            VStack(alignment: .leading, spacing: 6) {
                Text("Colors").font(.headline)
                Picker("Colors", selection: $model.mode) {
                    Text("Color").tag(ScanMode.color)
                    Text("Black & white").tag(ScanMode.gray)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            .disabled(model.busy)

            Spacer()

            Button(action: model.scan) {
                Label(model.scanning ? "Scanning…" : "Scan", systemImage: "doc.viewfinder")
                    .font(.title2.weight(.semibold))
                    .frame(minWidth: 150, minHeight: 40)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(model.busy)
        }
    }

    @ViewBuilder private var pagesArea: some View {
        if model.pages.isEmpty {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                    .foregroundStyle(.tertiary)
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.doc").font(.largeTitle).foregroundStyle(.tertiary)
                    Text("Scanned pages will show up here").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16)], spacing: 16) {
                    ForEach(Array(model.pages.enumerated()), id: \.element.id) { index, page in
                        VStack(spacing: 6) {
                            Image(nsImage: page.thumbnail)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(height: 170)
                                .shadow(radius: 1)
                                .padding(4)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(model.selection == page.id ? Color.accentColor : Color.clear, lineWidth: 3)
                                )
                            Text("Page \(index + 1)").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { model.selection = page.id }
                    }
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .onDeleteCommand { model.removeSelected() }
        }
    }
}
