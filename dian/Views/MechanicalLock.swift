//
//  MechanicalLock.swift
//  dian
//
//  Mindful friction: the 5-second mechanical long-press lock.
//
//  Overdue tasks cannot be migrated with a tap or swipe. The user must hold
//  for a continuous 5 seconds; a ring fills as they press, resets if they
//  lift early, and only fires (with haptics) once the full duration elapses.
//

import SwiftUI
import Combine

// MARK: - Progress ring

/// A thin notebook-style ring that fills clockwise from 0 → 1.
struct MechanicalRing: View {
    var progress: Double
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.hairline, lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Theme.accent,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "arrow.uturn.down")
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(Theme.accent.opacity(0.35 + 0.65 * progress))
        }
        .frame(width: size, height: size)
        .animation(.linear(duration: 0.05), value: progress)
    }
}

// MARK: - Hold-to-migrate modifier

struct HoldToMigrate: ViewModifier {
    /// When false the gesture is inert (e.g. task isn't overdue).
    var enabled: Bool
    var duration: Double = 5.0
    var onComplete: () -> Void

    @State private var pressing = false
    @State private var progress: Double = 0
    @State private var startedAt: Date = .now

    // 60fps driver — only acted upon while `pressing`.
    private let tick = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .trailing) {
                if enabled && pressing {
                    MechanicalRing(progress: progress)
                        .padding(.trailing, 10)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .gesture(enabled ? pressGesture : nil)
            .onReceive(tick) { now in
                guard enabled, pressing else { return }
                let elapsed = now.timeIntervalSince(startedAt)
                progress = min(elapsed / duration, 1)
                if progress >= 1 {
                    complete()
                }
            }
            .onChange(of: enabled) { _, isEnabled in
                if !isEnabled { reset() }
            }
    }

    private var pressGesture: some Gesture {
        // minimumDistance 0 → fires the moment the finger lands.
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !pressing else { return }
                pressing = true
                progress = 0
                startedAt = .now
                Haptics.soft()
            }
            .onEnded { _ in
                if progress < 1 { reset() }   // lifted early
            }
    }

    private func complete() {
        pressing = false
        progress = 0
        Haptics.success()
        onComplete()
    }

    private func reset() {
        withAnimation(.easeOut(duration: 0.2)) {
            pressing = false
            progress = 0
        }
    }
}

extension View {
    /// Require a continuous 5-second press before `onComplete` fires.
    func holdToMigrate(enabled: Bool,
                       duration: Double = 5.0,
                       onComplete: @escaping () -> Void) -> some View {
        modifier(HoldToMigrate(enabled: enabled, duration: duration, onComplete: onComplete))
    }
}
