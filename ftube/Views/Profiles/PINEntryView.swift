import SwiftUI

/// Four-digit parental PIN entry. `onSubmit` returns true when the PIN is accepted.
struct PINEntryView: View {
    let title: String
    var subtitle: String = ""
    /// Return `true` to accept and dismiss, `false` to shake and clear.
    let onSubmit: (String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var digits = ""
    @State private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 28) {
            Image(systemName: "lock.fill")
                .font(.system(size: 54))
                .foregroundStyle(.secondary)

            Text(title).font(.title.weight(.semibold))
            if !subtitle.isEmpty {
                Text(subtitle).font(.body).foregroundStyle(.secondary)
            }

            HStack(spacing: 22) {
                ForEach(0 ..< 4, id: \.self) { index in
                    Circle()
                        .strokeBorder(.white.opacity(0.4), lineWidth: 3)
                        .background(
                            Circle().fill(index < digits.count ? Color.white : .clear)
                        )
                        .frame(width: 30, height: 30)
                }
            }
            .offset(x: wrong ? -12 : 0)
            .animation(.default.repeatCount(3, autoreverses: true).speed(6), value: wrong)

            // Hidden field drives entry from the remote keyboard.
            TextField("PIN", text: $digits)
                .keyboardType(.numberPad)
                .focused($focused)
                .frame(width: 420)
                .onChange(of: digits) { _, new in
                    digits = String(new.filter(\.isNumber).prefix(4))
                    if digits.count == 4 { submit() }
                }

            if wrong {
                Text("Incorrect PIN").font(.callout).foregroundStyle(.red)
            }

            Button("Cancel") { dismiss() }
                .padding(.top, 10)
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.9).ignoresSafeArea())
        .onAppear { focused = true }
    }

    private func submit() {
        if onSubmit(digits) {
            dismiss()
        } else {
            wrong = true
            digits = ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { wrong = false }
        }
    }
}
