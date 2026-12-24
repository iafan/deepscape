//
//  AuthChallengeView.swift
//  Deepscape
//

import SwiftUI

/// A full-cover HTTP authentication prompt shown when a site issues a Basic /
/// Digest / NTLM challenge. Mirrors the error overlay: it sits on top of the
/// web view and collects a username/password to feed back to WebKit.
struct AuthChallengeView: View {
    let host: String
    let realm: String?
    /// True when a previous credential was rejected (previousFailureCount > 0).
    let failed: Bool
    var fgColor: Color
    var onSubmit: (String, String) -> Void
    var onCancel: () -> Void

    @State private var username = ""
    @State private var password = ""
    @FocusState private var focusedField: Field?

    private enum Field { case username, password }

    private func submit() {
        onSubmit(username, password)
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(fgColor.opacity(0.2))

            Text("Sign in to \(host)")
                .font(.system(size: 13))
                .foregroundStyle(fgColor.opacity(0.5))

            if let realm, !realm.isEmpty {
                Text(realm)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(fgColor.opacity(0.4))
                    .lineLimit(1)
                    .padding(.horizontal, 40)
            }

            if failed {
                Text("The username or password was incorrect.")
                    .font(.system(size: 11))
                    .foregroundStyle(.red.opacity(0.8))
            }

            VStack(spacing: 8) {
                TextField("Username", text: $username)
                    .focused($focusedField, equals: .username)
                    .singleLineInput($username, keeping: .firstLine)
                    .onSubmit { focusedField = .password }
                SecureField("Password", text: $password)
                    .focused($focusedField, equals: .password)
                    .singleLineInput($password, keeping: .firstLine)
                    .onSubmit { submit() }
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 260)

            HStack(spacing: 8) {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Sign In", action: submit)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.regular)
        }
        .onAppear { focusedField = .username }
    }
}

#Preview("Auth") {
    PlaceholderPanel(bgColor: Color(white: 0.1)) {
        AuthChallengeView(
            host: "example.com",
            realm: "Restricted Area",
            failed: true,
            fgColor: .white,
            onSubmit: { _, _ in },
            onCancel: {}
        )
    }
    .preferredColorScheme(.dark)
}
