import SwiftUI

struct AuthView: View {
    @ObservedObject var app: AppCoordinator
    @State private var email = ""
    @State private var password = ""
    @State private var manualPin = ""
    @State private var showServerField = false
    @State private var showPasswordForm = false

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer(minLength: 36)

                VStack(spacing: 24) {
                    // Brand Hero (aligned with apps/harmony/docs/login.jpg)
                    VStack(spacing: 12) {
                        BrandLogoMark(size: 64, cornerRadius: 18)
                            .shadow(color: Theme.cardShadow, radius: 14, y: 6)

                        Text("Aimo")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)

                        Text("登录你的卡片笔记")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.textSecondary)
                    }

                    // Action Surface
                    VStack(spacing: 14) {
                        if app.oidcEnabled {
                            Button {
                                Task { await app.signInWithOIDC() }
                            } label: {
                                HStack(spacing: 8) {
                                    if app.isAuthenticating {
                                        ProgressView().controlSize(.small).tint(.white)
                                    } else {
                                        Image(systemName: "person.badge.key.fill")
                                            .font(.system(size: 14))
                                    }
                                    Text("使用统一账号登录")
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                            }
                            .buttonStyle(AimoPrimaryButtonStyle(compact: false, pill: true))
                            .disabled(app.isAuthenticating)

                            if app.oidcAuthenticator.lastVerifier != nil {
                                HStack(spacing: 8) {
                                    TextField("输入 8 位登录码（兜底）", text: $manualPin)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 13, design: .monospaced))
                                        .padding(.horizontal, 12)
                                        .frame(height: 36)
                                        .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .onSubmit {
                                            Task { await app.redeemOidcManualCode(manualPin) }
                                        }
                                    Button("验证") {
                                        Task { await app.redeemOidcManualCode(manualPin) }
                                    }
                                    .buttonStyle(AimoTintedButtonStyle())
                                    .disabled(manualPin.trimmingCharacters(in: .whitespaces).count != 8 || app.isAuthenticating)
                                }
                            }
                        }

                        if !app.oidcEnabled || showPasswordForm {
                            VStack(spacing: 10) {
                                TextField("邮箱", text: $email)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 14))
                                    .padding(.horizontal, 14)
                                    .frame(height: 42)
                                    .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .disabled(app.isAuthenticating)

                                SecureField("密码", text: $password)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 14))
                                    .padding(.horizontal, 14)
                                    .frame(height: 42)
                                    .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .disabled(app.isAuthenticating)
                                    .onSubmit {
                                        Task { await app.signInWithPassword(email: email, password: password) }
                                    }

                                Button {
                                    Task { await app.signInWithPassword(email: email, password: password) }
                                } label: {
                                    HStack(spacing: 6) {
                                        if app.isAuthenticating { ProgressView().controlSize(.small) }
                                        Text("邮箱密码登录")
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 22)
                                }
                                .buttonStyle(AimoSecondaryButtonStyle(compact: false, pill: true))
                                .disabled(app.isAuthenticating || email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                            }
                            .padding(.top, 2)
                        } else {
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showPasswordForm = true
                                }
                            } label: {
                                Text("使用邮箱密码登录")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(Theme.link)
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }

                        if let error = app.authError {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .foregroundStyle(Theme.danger)
                                    .font(.system(size: 13))
                                Text(error)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.danger)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(11)
                            .background(Theme.dangerBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        // Subtle server origin selector
                        VStack(spacing: 8) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showServerField.toggle()
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 11))
                                    Text(app.origin)
                                        .font(.system(size: 11.5, design: .monospaced))
                                    Image(systemName: showServerField ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9.5))
                                }
                                .foregroundStyle(Theme.textTertiary)
                            }
                            .buttonStyle(.plain)

                            if showServerField {
                                TextField("https://aimo.plus", text: $app.origin)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .padding(.horizontal, 12)
                                    .frame(height: 36)
                                    .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .onSubmit {
                                        Task { await app.checkOidcStatus() }
                                    }
                            }
                        }
                        .padding(.top, 6)
                    }
                    .padding(26)
                    .frame(width: 368)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                    .shadow(color: Theme.cardShadow, radius: 22, y: 10)
                }

                Spacer(minLength: 36)
            }
            .padding(28)
        }
        .task {
            await app.checkOidcStatus()
        }
    }
}
