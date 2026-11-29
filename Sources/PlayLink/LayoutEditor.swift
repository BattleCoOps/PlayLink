import SwiftUI

/// Full-screen editor for the on-screen controller: drag to move, pinch or use the
/// slider to resize, show/hide controls, keep several named layouts.
struct LayoutEditorView: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var store = Store.shared
    let restorePortrait: Bool

    @State var layout: ControllerLayout
    @State var selected: ControlKind?
    @State var undoStack: [ControllerLayout] = []
    @State var redoStack: [ControllerLayout] = []
    @State var snap = true
    @State var dragOrigin: CGPoint?
    @State var scaleOrigin: Double?
    @State var guideX = false
    @State var guideY = false
    @State var showNewLayout = false
    @State var newLayoutName = ""
    @State var showRename = false
    @State var renameText = ""
    @State var confirmReset = false
    @State var confirmDelete = false
    private let previewPad = VirtualPad()

    private let snapStep = 0.025

    init(restorePortrait: Bool) {
        self.restorePortrait = restorePortrait
        _layout = State(initialValue: Store.shared.controls.activeLayout)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let s = ControllerLayout.screenScale(height: size.height, userScale: store.controls.touchScale)
            ZStack {
                EditorBackground()
                    .onTapGesture { selected = nil }
                if snap { GridLines(step: snapStep * 2) }
                if guideX {
                    Rectangle().fill(Theme.accent)
                        .frame(width: 1.5, height: size.height)
                        .position(x: size.width / 2, y: size.height / 2)
                        .allowsHitTesting(false)
                }
                if guideY {
                    Rectangle().fill(Theme.accent)
                        .frame(width: size.width, height: 1.5)
                        .position(x: size.width / 2, y: size.height / 2)
                        .allowsHitTesting(false)
                }

                ForEach(layout.controls.filter { !$0.hidden }) { placement in
                    control(placement, in: size, scale: s)
                }

                VStack {
                    toolbar
                    Spacer()
                    inspector
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 16)
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { Orientation.set(.landscape) }
        .onDisappear { if restorePortrait { Orientation.set(.portrait) } }
        .alert("New layout", isPresented: $showNewLayout) {
            TextField("Name", text: $newLayoutName)
            Button("Create") { createLayout() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Starts as a copy of \"\(layout.name)\".")
        }
        .alert("Rename layout", isPresented: $showRename) {
            TextField("Name", text: $renameText)
            Button("Save") {
                let name = renameText.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { layout.name = name }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Reset \"\(layout.name)\" to the default layout?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                record()
                layout.controls = ControllerLayout.standard().controls
                selected = nil
            }
        }
        .confirmationDialog("Delete \"\(layout.name)\"?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete layout", role: .destructive) { deleteLayout() }
        }
    }

    // MARK: - Controls on the canvas

    private func control(_ placement: ControlPlacement, in size: CGSize, scale s: CGFloat) -> some View {
        let unit = s * CGFloat(placement.scale)
        let width = placement.kind.baseSize.width * unit
        let height = placement.kind.baseSize.height * unit
        let isSelected = selected == placement.kind
        return ZStack {
            ControlView(kind: placement.kind, pad: previewPad, unit: unit)
                .environment(\.controlsInteractive, false)
                .allowsHitTesting(false)
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(-6)
            }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if dragOrigin == nil {
                    record()
                    dragOrigin = CGPoint(x: placement.x, y: placement.y)
                    selected = placement.kind
                }
                guard let origin = dragOrigin else { return }
                var x = origin.x + value.translation.width / size.width
                var y = origin.y + value.translation.height / size.height
                if snap {
                    x = (x / snapStep).rounded() * snapStep
                    y = (y / snapStep).rounded() * snapStep
                }
                guideX = abs(x - 0.5) < 0.012
                guideY = abs(y - 0.5) < 0.012
                if guideX { x = 0.5 }
                if guideY { y = 0.5 }
                update(placement.kind) {
                    $0.x = min(0.99, max(0.01, x))
                    $0.y = min(0.99, max(0.01, y))
                }
            }
            .onEnded { _ in
                dragOrigin = nil
                guideX = false
                guideY = false
            })
        .simultaneousGesture(MagnifyGesture()
            .onChanged { value in
                if scaleOrigin == nil {
                    record()
                    scaleOrigin = placement.scale
                    selected = placement.kind
                }
                let next = (scaleOrigin ?? 1) * Double(value.magnification)
                update(placement.kind) { $0.scale = min(2, max(0.5, next)) }
            }
            .onEnded { _ in scaleOrigin = nil })
        .simultaneousGesture(TapGesture().onEnded {
            selected = isSelected ? nil : placement.kind
            Theme.haptic()
        })
        .position(x: placement.x * size.width, y: placement.y * size.height)
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(ControlKind.allCases) { kind in
                    Toggle(isOn: Binding(
                        get: { !(placement(kind)?.hidden ?? true) },
                        set: { visible in
                            record()
                            update(kind) { $0.hidden = !visible }
                            if !visible && selected == kind { selected = nil }
                        })) {
                        Label(kind.label, systemImage: kind.icon)
                    }
                }
            } label: {
                pill("Buttons", icon: "circle.grid.3x3.fill")
            }

            Menu {
                let hidden = layout.controls.filter(\.hidden)
                if hidden.isEmpty {
                    Text("Every control is already on screen")
                }
                ForEach(hidden) { placement in
                    Button {
                        record()
                        update(placement.kind) {
                            $0.hidden = false
                            $0.x = 0.5
                            $0.y = 0.5
                        }
                        selected = placement.kind
                    } label: {
                        Label(placement.kind.label, systemImage: placement.kind.icon)
                    }
                }
            } label: {
                pill("Add", icon: "plus")
            }

            Menu {
                ForEach(store.controls.layouts) { item in
                    Button {
                        switchLayout(to: item.id)
                    } label: {
                        if item.id == layout.id {
                            Label(item.name, systemImage: "checkmark")
                        } else {
                            Text(item.name)
                        }
                    }
                }
                Divider()
                Button {
                    newLayoutName = ""
                    showNewLayout = true
                } label: {
                    Label("New layout", systemImage: "plus.square.on.square")
                }
                Button {
                    renameText = layout.name
                    showRename = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                if store.controls.layouts.count > 1 {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete layout", systemImage: "trash")
                    }
                }
            } label: {
                pill(layout.name, icon: "square.3.layers.3d")
            }

            iconButton("arrow.uturn.backward", enabled: !undoStack.isEmpty) { undo() }
            iconButton("arrow.uturn.forward", enabled: !redoStack.isEmpty) { redo() }
            iconButton("square.grid.2x2", enabled: true, highlighted: snap) { snap.toggle() }
            iconButton("arrow.counterclockwise", enabled: true, tint: .red) { confirmReset = true }
            iconButton("checkmark", enabled: true, tint: Theme.accent) { save() }
        }
    }

    private func pill(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Color.black.opacity(0.55), in: Capsule())
    }

    private func iconButton(_ icon: String, enabled: Bool, highlighted: Bool = false, tint: Color = .white,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(highlighted ? Theme.navy : tint)
                .frame(width: 46, height: 40)
                .background(highlighted ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.black.opacity(0.55)), in: Capsule())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    // MARK: - Inspector

    @ViewBuilder
    private var inspector: some View {
        if let kind = selected, let current = placement(kind) {
            HStack(spacing: 14) {
                Label(kind.label, systemImage: kind.icon)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 150, alignment: .leading)
                Image(systemName: "minus.magnifyingglass").foregroundStyle(Theme.secondaryText)
                Slider(value: Binding(
                    get: { current.scale },
                    set: { value in update(kind) { $0.scale = value } }),
                       in: 0.5...2, onEditingChanged: { editing in if editing { record() } })
                    .frame(maxWidth: 260)
                Image(systemName: "plus.magnifyingglass").foregroundStyle(Theme.secondaryText)
                Text("\(Int(current.scale * 100))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 44)
                Button("Hide") {
                    record()
                    update(kind) { $0.hidden = true }
                    selected = nil
                }
                .buttonStyle(GlassButtonStyle())
                Button {
                    selected = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(GlassButtonStyle())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.6), in: Capsule())
        } else {
            Text("Drag to move · Pinch or tap to resize · Buttons and Add show or hide controls")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.45), in: Capsule())
        }
    }

    // MARK: - Editing

    private func placement(_ kind: ControlKind) -> ControlPlacement? {
        layout.controls.first(where: { $0.kind == kind })
    }

    private func update(_ kind: ControlKind, _ change: (inout ControlPlacement) -> Void) {
        guard let index = layout.controls.firstIndex(where: { $0.kind == kind }) else { return }
        change(&layout.controls[index])
    }

    /// Saves the current state for undo.
    private func record() {
        undoStack.append(layout)
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(layout)
        layout = previous
        Theme.haptic()
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(layout)
        layout = next
        Theme.haptic()
    }

    private func save() {
        store.controls.activeLayout = layout
        Theme.haptic(.medium)
        dismiss()
    }

    private func switchLayout(to id: UUID) {
        guard id != layout.id, let target = store.controls.layouts.first(where: { $0.id == id }) else { return }
        store.controls.activeLayout = layout // keep edits to the one we're leaving
        layout = target.normalized()
        store.controls.activeLayoutID = id
        undoStack.removeAll()
        redoStack.removeAll()
        selected = nil
    }

    private func createLayout() {
        store.controls.activeLayout = layout
        var copy = layout
        copy.id = UUID()
        let name = newLayoutName.trimmingCharacters(in: .whitespaces)
        copy.name = name.isEmpty ? "Layout \(store.controls.layouts.count + 1)" : name
        store.controls.activeLayout = copy
        layout = copy
        undoStack.removeAll()
        redoStack.removeAll()
    }

    private func deleteLayout() {
        guard store.controls.layouts.count > 1 else { return }
        var controls = store.controls
        controls.layouts.removeAll { $0.id == layout.id }
        let next = controls.layouts[0]
        controls.activeLayoutID = next.id
        store.controls = controls
        layout = next.normalized()
        undoStack.removeAll()
        redoStack.removeAll()
        selected = nil
    }
}

// MARK: - Backdrop

private struct EditorBackground: View {
    var body: some View {
        ZStack {
            Color(red: 0.11, green: 0.11, blue: 0.13)
            ForEach(0..<4) { i in
                Wave(phase: Double(i) * 0.9, amplitude: 0.08 + Double(i) * 0.02, baseline: 0.25 + Double(i) * 0.18)
                    .fill(Color.white.opacity(0.035 + Double(i) * 0.01))
            }
        }
        .ignoresSafeArea()
    }
}

private struct Wave: Shape {
    let phase: Double
    let amplitude: Double
    let baseline: Double

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let steps = 60
        p.move(to: CGPoint(x: 0, y: rect.maxY))
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let y = baseline + amplitude * sin(t * .pi * 2 + phase)
            p.addLine(to: CGPoint(x: rect.width * t, y: rect.height * y))
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct GridLines: View {
    let step: Double

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = step
            while x < 1 {
                path.move(to: CGPoint(x: size.width * x, y: 0))
                path.addLine(to: CGPoint(x: size.width * x, y: size.height))
                x += step
            }
            var y = step
            while y < 1 {
                path.move(to: CGPoint(x: 0, y: size.height * y))
                path.addLine(to: CGPoint(x: size.width, y: size.height * y))
                y += step
            }
            context.stroke(path, with: .color(.white.opacity(0.06)), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}
