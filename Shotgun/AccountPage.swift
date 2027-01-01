import SwiftUI

/// A password field with a button to look at what was typed.
struct SecretField: View {
    let title: String
    @Binding var text: String
    var new = false
    @State private var shown = false
    var body: some View {
        HStack {
            Group { if shown { TextField(title, text: $text) } else { SecureField(title, text: $text) } }
                .textContentType(new ? .newPassword : .password).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(shown ? "Hide" : "Show") { shown.toggle() }.buttonStyle(.borderless).accessibilityLabel(shown ? "Hide password" : "Show password")
        }
    }
}

/// Four parts that fill up while the password gets harder to guess.
struct StrengthBar: View {
    let strength: Strength
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) { ForEach(1...4, id: \.self) { Capsule().fill($0 <= strength.level ? color : Color.lift).frame(height: 6) } }
            Text([strength.label, strength.hint].filter { !$0.isEmpty }.joined(separator: ". ")).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
        }
        .animation(.easeOut(duration: 0.2), value: strength.level).accessibilityElement(children: .ignore).accessibilityLabel("Password strength").accessibilityValue("\(strength.label) \(strength.hint)")
    }
    private var color: Color { switch strength.level { case 1: .red; case 2: .orange; case 3: .yellow; default: .green } }
}

/// A username field that says at once whether the name can be had.
struct UsernameField: View {
    @Binding var text: String
    var mine = ""
    @Environment(Friends.self) private var friends
    @State private var says = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Username", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
            if !says.isEmpty { Text(says).font(.system(size: 14)).foregroundStyle(.secondary) }
        }
        .task(id: text) {
            let name = Username.tidy(text)
            guard !name.isEmpty, name != mine else { says = ""; return }
            if let wrong = Username.trouble(name) { says = wrong; return }
            says = ""
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let free = await friends.isFree(name), !Task.isCancelled else { return }
            says = free ? "\(name) is free" : "\(name) is taken"
        }
    }
}

/// Create an account, log in, or ask for a new password.
struct Door: View {
    enum Way { case logIn, register, forgot }
    @Environment(Friends.self) private var friends
    @State private var way = Way.logIn
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var car = ""
    @State private var says: String?

    var body: some View {
        let strength = Strength.of(password, personal: [Username.tidy(name), mail])
        if friends.me != nil {
            Section {
                UsernameField(text: $name); TextField("Your car, if you like", text: $car)
                send("Take it") { Username.trouble(Username.tidy(name)) } action: { await friends.rename(name: Username.tidy(name), car: trimmedCar) }
                Button("Log out") { Task { await friends.logOut() } }
            } header: { Text("Pick a username") } footer: { Text("Your account is ready. It only needs a name.") }
        } else {
            switch way {
            case .register:
                Section {
                    UsernameField(text: $name).onChange(of: name + email + password) { says = nil }
                    mailField
                    SecretField(title: "Password", text: $password, new: true)
                    StrengthBar(strength: strength)
                    TextField("Your car, if you like", text: $car)
                    send("Create account") { Username.trouble(Username.tidy(name)) ?? (Username.isEmail(mail) ? nil : "Type your email address") ?? (strength.isAllowed ? nil : strength.hint) } action: { await friends.register(name: Username.tidy(name), car: trimmedCar, email: mail, password: password) }
                    go("I have an account", .logIn)
                } header: { Text("Create an account") } footer: { Text("For friends and ranks. Everything else in Shotgun works without one. Friends see your username, car and this month's kilometres, trips, score and points, never your email. They see where you drive only if you switch that on under Friends. It is kept on Google's Firebase.") }
            case .logIn:
                Section {
                    mailField
                    SecretField(title: "Password", text: $password)
                    send("Log in") { Username.isEmail(mail) ? (password.isEmpty ? "Type your password" : nil) : "Type your email address" } action: { await friends.logIn(email: mail, password: password) }
                    go("Create an account", .register)
                    go("Forgot password", .forgot)
                } header: { Text("Log in to see your friends") }
            case .forgot:
                Section {
                    mailField
                    send("Send the link") { Username.isEmail(mail) ? nil : "Type your email address" } action: { await friends.forgot(email: mail) ?? "If this email has an account, the link is on its way. Look in the spam folder too" }
                    go("Back to log in", .logIn)
                } header: { Text("Forgot your password") } footer: { Text("You get a mail with a link to set a new one.") }
            }
        }
    }
    private var mail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedCar: String { String(car.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
    private var mailField: some View { TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled() }
    private func go(_ title: String, _ to: Way) -> some View { Button(title) { way = to; says = nil; password = "" } }
    @ViewBuilder private func send(_ title: String, check: @escaping () -> String?, action: @escaping () async -> String?) -> some View {
        if let says { Text(says).font(.system(size: 17, weight: .semibold)) }
        Button(title) { says = check(); if says == nil { Task { says = await action(); if friends.joined { password = ""; await friends.refresh() } } } }.font(.system(size: 19, weight: .bold)).disabled(friends.busy)
    }
}

struct AccountPage: View {
    @Environment(Friends.self) private var friends
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var car = ""
    @State private var old = ""
    @State private var new = ""
    @State private var mailPassword = ""
    @State private var mail = ""
    @State private var endPassword = ""
    @State private var sure = ""
    @State private var says: (part: String, text: String)?

    var body: some View {
        let me = friends.me, strength = Strength.of(new, personal: [me?.name ?? "", me?.email ?? ""]), address = mail.trimmingCharacters(in: .whitespacesAndNewlines)
        List {
            Section("Account") {
                LabeledContent("Username", value: me?.name ?? "")
                LabeledContent("Email") { VStack(alignment: .trailing) { Text(me?.email ?? ""); Text(me?.verified == true ? "Confirmed" : "Not confirmed yet").font(.system(size: 14)) } }
            }
            Section {
                UsernameField(text: $name, mine: me?.name ?? ""); TextField("Your car, if you like", text: $car)
                part("Save") { Username.trouble(Username.tidy(name)) } action: { await friends.rename(name: Username.tidy(name), car: String(car.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))) } done: { "Saved" }
            } header: { Text("Username and car") } footer: { Text("Friends see the new name at once. Your old one becomes free for others.") }
            Section {
                SecretField(title: "Current password", text: $old); SecretField(title: "New password", text: $new, new: true); StrengthBar(strength: strength)
                part("Change password") { old.isEmpty ? "Type your current password" : old == new ? "That is the same password" : strength.isAllowed ? nil : strength.hint } action: { await friends.changePassword(old: old, new: new) } done: { old = ""; new = ""; return "Password changed" }
            } header: { Text("Password") } footer: { Text("All your other phones and browsers are logged out.") }
            Section {
                SecretField(title: "Current password", text: $mailPassword)
                TextField("New email", text: $mail).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                part("Send the link") { mailPassword.isEmpty ? "Type your current password" : Username.isEmail(address) ? nil : "Type the new email address" } action: { await friends.changeEmail(password: mailPassword, to: address) } done: { mailPassword = ""; return "Open the link in the mail to \(address)" }
            } header: { Text("Email") } footer: { Text("The new address gets a link. It changes when you open it, then log in again.") }
            Section { Button("Log out") { Task { await friends.logOut(); dismiss() } } }
            Section {
                SecretField(title: "Current password", text: $endPassword)
                TextField("Type \(me?.name ?? "") to confirm", text: $sure).textInputAutocapitalization(.never).autocorrectionDisabled()
                part("Delete my account", red: true) { endPassword.isEmpty ? "Type your current password" : Username.tidy(sure) == me?.name ? nil : "Type \(me?.name ?? "") to confirm" } action: { await friends.deleteAccount(password: endPassword) } done: { dismiss(); return "" }
            } header: { Text("Delete account") } footer: { Text("Your account, username, points and friendships are deleted for good. Your trips stay on this iPhone.") }
        }
        .navigationTitle("Account").navigationBarTitleDisplayMode(.inline)
        .onChange(of: name + old + new + mail + mailPassword + endPassword + sure) { if says?.text != "Password changed", says?.part != "Send the link" { says = nil } }
        .onAppear { name = me?.name ?? ""; car = me?.car ?? "" }
        // Logged out from somewhere else.
        .onChange(of: friends.me == nil) { if friends.me == nil { dismiss() } }
    }
    @ViewBuilder private func part(_ title: String, red: Bool = false, check: @escaping () -> String?, action: @escaping () async -> String?, done: @escaping () -> String) -> some View {
        if let says, says.part == title, !says.text.isEmpty { Text(says.text).font(.system(size: 17, weight: .semibold)) }
        Button(title, role: red ? .destructive : nil) { if let wrong = check() { says = (title, wrong) } else { says = nil; Task { if let wrong = await action() { says = (title, wrong) } else { says = (title, done()) } } } }.disabled(friends.busy)
    }
}
