import SwiftUI

/// Reproductor a pantalla completa de la música guardada.
struct NowPlayingSheet: View {
    @ObservedObject private var player = LocalPlayer.shared
    @State private var scrub: Double?
    @State private var backdrop: UIImage?

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width - 56, geo.size.height * 0.45)
            VStack(spacing: 0) {
                Spacer(minLength: 24)
                Artwork(song: player.current, size: side, radius: 22)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                    .scaleEffect(player.isPlaying ? 1 : 0.9)
                    .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
                Spacer(minLength: 24)

                VStack(alignment: .leading, spacing: 4) {
                    Text(player.current?.title ?? "—")
                        .font(.title2.weight(.bold)).lineLimit(1)
                    Text(player.current?.artist ?? "")
                        .font(.body).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                scrubber.padding(.top, 22)
                controls.padding(.top, 18)
                Spacer(minLength: 30)
            }
            .padding(.horizontal, 28)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background { background }
        .task(id: player.current?.id) { backdrop = await ArtworkLoader.shared.image(for: player.current) }
        .preferredColorScheme(.dark)
    }

    private var background: some View {
        ZStack {
            Color.black
            if let backdrop {
                Image(uiImage: backdrop).resizable().scaledToFill()
                    .blur(radius: 60).opacity(0.55)
            } else {
                Theme.accent.opacity(0.25).blur(radius: 60)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: backdrop)
    }

    private var scrubber: some View {
        let total = max(player.duration, 1)
        let value = scrub ?? min(player.elapsed, total)
        return VStack(spacing: 6) {
            Slider(value: Binding(get: { value }, set: { scrub = $0 }), in: 0...total, onEditingChanged: { editing in
                if !editing, let target = scrub {
                    player.seek(to: target)
                    scrub = nil
                }
            })
            .tint(.white)
            HStack {
                Text(Theme.time(value))
                Spacer()
                Text("-" + Theme.time(max(total - value, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.secondary)
        }
    }

    private var controls: some View {
        HStack {
            Button { Theme.tap(); player.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.shuffle ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondary))
            }
            .accessibilityLabel("Aleatorio")
            Spacer()
            Button { Theme.tap(); player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 28))
            }
            .accessibilityLabel("Anterior")
            Spacer()
            Button { Theme.tap(); player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.black)
                    .frame(width: 76, height: 76)
                    .background(Circle().fill(.white))
            }
            .accessibilityLabel(player.isPlaying ? "Pausa" : "Reproducir")
            Spacer()
            Button { Theme.tap(); player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 28))
            }
            .accessibilityLabel("Siguiente")
            Spacer()
            Button { Theme.tap(); player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? AnyShapeStyle(Theme.secondary) : AnyShapeStyle(Theme.accent))
            }
            .accessibilityLabel("Repetir")
        }
        .buttonStyle(Pressable())
        .foregroundStyle(.white)
    }
}
