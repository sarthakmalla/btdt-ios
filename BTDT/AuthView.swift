import SwiftUI
import AuthenticationServices
import PhotosUI

struct AuthView: View {
    @EnvironmentObject var store: BTDTStore
    enum AuthMode { case signIn, signUp }
    @State private var mode: AuthMode = .signIn
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showPassword = false
    @State private var acceptedTerms = true
    @State private var errorMessage: String? = nil
    @State private var oauthProvider: String? = nil
    @State private var oauthName = ""
    @State private var oauthEmail = ""
    @AppStorage("btdt_registered_emails") private var registeredEmailsRaw = ""

    private var registeredEmails: Set<String> {
        Set(registeredEmailsRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    private func markRegistered(_ email: String) {
        var set = registeredEmails
        set.insert(email.lowercased())
        registeredEmailsRaw = set.sorted().joined(separator: ",")
    }

    private let allCountries: [String] = {
        let locale = Locale(identifier: "en_US")
        return Locale.Region.isoRegions
            .filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }
            .compactMap { locale.localizedString(forRegionCode: $0.identifier) }
            .sorted()
    }()

    private func isValidEmail(_ value: String) -> Bool {
        let pattern = #"^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    private func submitSignIn() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !SupabaseConfig.isConfigured {
            if trimmedEmail == "1" && password == "1" {
                errorMessage = nil
                store.completeAuth(name: "Admin", email: "admin@btdt.app", admin: true)
                return
            }
            let menteeAccounts: [String: (String, String)] = [
                "2": ("Priya Deshmukh", "priya@btdt.app"),
                "3": ("Karthik Nair", "karthik@btdt.app"),
                "4": ("Riya Verma", "riya@btdt.app")
            ]
            if let mentee = menteeAccounts[trimmedEmail], password == trimmedEmail {
                errorMessage = nil
                store.userRole = "student"
                store.studentOnboarded = true
                store.completeAuth(name: mentee.0, email: mentee.1)
                return
            }
        }
        if !isValidEmail(trimmedEmail) {
            errorMessage = "Enter a valid email address."
            return
        }
        if password.count < 8 || password.rangeOfCharacter(from: .uppercaseLetters) == nil || password.rangeOfCharacter(from: .decimalDigits) == nil {
            errorMessage = "Password needs 8+ chars, 1 uppercase letter, and 1 number."
            return
        }
        errorMessage = nil
        Task {
            do {
                if let profile = try await SupabaseService.shared.signIn(email: trimmedEmail, password: password) {
                    store.applyRemoteProfile(profile)
                    let displayName = profile.full_name.isEmpty ? (store.userName.isEmpty ? "Student" : store.userName) : profile.full_name
                    store.completeAuth(name: displayName, email: trimmedEmail, admin: profile.role == "admin")
                } else {
                    store.completeAuth(name: store.userName.isEmpty ? "Student" : store.userName, email: trimmedEmail)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func submitSignUp() {
        let fName = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lName = lastName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)

        if fName.count < 2 || lName.count < 1 {
            errorMessage = "Enter your first and last name."
            return
        }
        if !isValidEmail(trimmedEmail) {
            errorMessage = "Enter a valid email address."
            return
        }
        if password.count < 8 || password.rangeOfCharacter(from: .uppercaseLetters) == nil || password.rangeOfCharacter(from: .decimalDigits) == nil {
            errorMessage = "Password needs 8+ chars, 1 uppercase letter, and 1 number."
            return
        }
        if password != confirmPassword {
            errorMessage = "Passwords do not match."
            return
        }
        if !acceptedTerms {
            errorMessage = "Please accept the Terms & Privacy Policy."
            return
        }
        errorMessage = nil
        let isNew = !registeredEmails.contains(trimmedEmail.lowercased())
        if isNew {
            store.studentOnboarded = false
            store.userRole = ""
        }
        markRegistered(trimmedEmail)
        let fullName = "\(fName) \(lName)"
        Task {
            do {
                try await SupabaseService.shared.signUp(email: trimmedEmail, password: password, fullName: fullName)
                if SupabaseConfig.isConfigured && SupabaseService.shared.accessToken == nil {
                    errorMessage = "Verification link sent to \(trimmedEmail). Confirm your email, then log in."
                    mode = .signIn
                } else {
                    store.completeAuth(name: fullName, email: trimmedEmail)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private var passwordStrength: Int {
        var score = 0
        if password.count >= 8 { score += 1 }
        if password.rangeOfCharacter(from: .uppercaseLetters) != nil { score += 1 }
        if password.rangeOfCharacter(from: .decimalDigits) != nil { score += 1 }
        if password.rangeOfCharacter(from: CharacterSet(charactersIn: "!@#$%^&*")) != nil { score += 1 }
        return score
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 20) {
                // Top Bar
                HStack {
                    if mode == .signUp {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                errorMessage = nil
                                mode = .signIn
                            }
                        } label: {
                            Image(systemName: "arrow.left")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Color.cardSurface.opacity(0.9))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.1), lineWidth: 0.8))
                        }
                    } else {
                        BTDTLogoMark(size: 20)
                    }
                    Spacer()
                    Text(mode == .signIn ? "Log in" : "Sign up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Color.clear.frame(width: 36, height: 36)
                }
                .padding(.top, 8)

                if mode == .signIn {
                    ZStack {
                        Circle()
                            .fill(Color.crimzon.opacity(0.18))
                            .frame(width: 72, height: 72)
                            .blur(radius: 14)
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.black.opacity(0.85))
                            .frame(width: 58, height: 58)
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.crimzon.opacity(0.4), lineWidth: 1))
                        BTDTLogoMark(size: 24)
                    }
                    .padding(.top, 4)

                    VStack(spacing: 6) {
                        Text("Welcome back!")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Log in and pick up your move right where you left off.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 12) {
                        HStack(spacing: 10) {
                            Image(systemName: "envelope")
                                .foregroundStyle(.white.opacity(0.55))
                            TextField("Email address", text: $email)
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color.cardSurface.opacity(0.9))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 10) {
                            Image(systemName: "lock")
                                .foregroundStyle(.white.opacity(0.55))
                            Group {
                                if showPassword {
                                    TextField("Password", text: $password)
                                } else {
                                    SecureField("Password", text: $password)
                                }
                            }
                            .textContentType(.oneTimeCode)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            Button { showPassword.toggle() } label: {
                                Image(systemName: showPassword ? "eye" : "eye.slash")
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color.cardSurface.opacity(0.9))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.9))
                        .clipShape(Capsule())
                    }
                } else {
                    VStack(spacing: 6) {
                        Text("Create account")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("Connect with verified seniors from home already at campus.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 4)

                    VStack(spacing: 11) {
                        HStack(spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "person")
                                    .foregroundStyle(.white.opacity(0.55))
                                TextField("First name", text: $firstName)
                                    .textContentType(.givenName)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 13)
                            .background(Color.cardSurface.opacity(0.9))
                            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.9))
                            .clipShape(Capsule())

                            TextField("Last name", text: $lastName)
                                .textContentType(.familyName)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 13)
                                .background(Color.cardSurface.opacity(0.9))
                                .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.9))
                                .clipShape(Capsule())
                        }

                        HStack {
                            Image(systemName: "globe")
                                .foregroundStyle(.white.opacity(0.55))
                            Text("From")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.75))
                            Spacer()
                            Picker("Country", selection: $store.homeCountry) {
                                ForEach(allCountries, id: \.self) { Text($0).tag($0) }
                            }
                            .tint(Color.crimzon)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.cardSurface.opacity(0.9))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 10) {
                            Image(systemName: "envelope")
                                .foregroundStyle(.white.opacity(0.55))
                            TextField("Email address", text: $email)
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface.opacity(0.9))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.9))
                        .clipShape(Capsule())

                        HStack(spacing: 10) {
                            Image(systemName: "lock")
                                .foregroundStyle(.white.opacity(0.55))
                            Group {
                                if showPassword {
                                    TextField("Set password", text: $password)
                                } else {
                                    SecureField("Set password", text: $password)
                                }
                            }
                            .textContentType(.oneTimeCode)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            Button { showPassword.toggle() } label: {
                                Image(systemName: showPassword ? "eye" : "eye.slash")
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface.opacity(0.9))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.9))
                        .clipShape(Capsule())

                        // 4-bar password strength indicator
                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { idx in
                                Capsule()
                                    .fill(idx < passwordStrength ? Color.crimzon : Color.white.opacity(0.12))
                                    .frame(height: 3)
                            }
                            Text(passwordStrength >= 3 ? "Strong" : (password.isEmpty ? "" : "Weak"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(passwordStrength >= 3 ? Color.crimzon : .white.opacity(0.5))
                        }
                        .padding(.horizontal, 6)

                        HStack(spacing: 10) {
                            Image(systemName: "lock.rotation")
                                .foregroundStyle(.white.opacity(0.55))
                            SecureField("Confirm password", text: $confirmPassword)
                                .textContentType(.oneTimeCode)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Color.cardSurface.opacity(0.9))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.9))
                        .clipShape(Capsule())

                        Button { acceptedTerms.toggle() } label: {
                            HStack(spacing: 8) {
                                Image(systemName: acceptedTerms ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(acceptedTerms ? Color.crimzon : .white.opacity(0.5))
                                Text("I agree to the **Terms** & **Privacy Policy**")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.75))
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 4)
                    }
                }

                if let err = errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(err)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }

                Button {
                    if mode == .signIn {
                        submitSignIn()
                    } else {
                        submitSignUp()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(mode == .signIn ? "Log in" : "Create account")
                            .font(.headline)
                        Image(systemName: "arrow.right")
                            .font(.subheadline.weight(.bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.crimzon)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .shadow(color: Color.crimzon.opacity(0.32), radius: 12, y: 5)
                }
                .buttonStyle(.plain)

                HStack(spacing: 10) {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.8)
                    Text("or continue with")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.45))
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.8)
                }

                HStack(spacing: 10) {
                    Button {
                        Task {
                            do {
                                if let profile = try await SupabaseService.shared.signInWithGoogle() {
                                    store.applyRemoteProfile(profile)
                                    let name = profile.full_name.isEmpty ? "Student" : profile.full_name
                                    store.completeAuth(name: name, email: profile.email, admin: profile.role == "admin")
                                }
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("G").font(.subheadline.bold()).foregroundStyle(Color.crimzon)
                            Text("Google").font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.cardSurface.opacity(0.9))
                        .foregroundStyle(.white)
                        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.9))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    SignInWithAppleButton(.continue) { request in
                        request.requestedScopes = [.fullName, .email]
                    } onCompletion: { result in
                        switch result {
                        case .success(let auth):
                            if let cred = auth.credential as? ASAuthorizationAppleIDCredential {
                                let fullName = [cred.fullName?.givenName, cred.fullName?.familyName]
                                    .compactMap { $0 }
                                    .joined(separator: " ")
                                let emailAddr = cred.email ?? "\(cred.user)@privaterelay.appleid.com"
                                if let tokenData = cred.identityToken,
                                   let idToken = String(data: tokenData, encoding: .utf8),
                                   SupabaseConfig.isConfigured {
                                    Task {
                                        do {
                                            if let profile = try await SupabaseService.shared.signInWithApple(idToken: idToken, fullName: fullName, email: emailAddr) {
                                                store.applyRemoteProfile(profile)
                                                let name = profile.full_name.isEmpty ? (fullName.isEmpty ? "Student" : fullName) : profile.full_name
                                                store.completeAuth(name: name, email: profile.email, admin: profile.role == "admin")
                                            }
                                        } catch {
                                            errorMessage = error.localizedDescription
                                        }
                                    }
                                } else {
                                    let isNew = !registeredEmails.contains(emailAddr.lowercased())
                                    if isNew {
                                        store.studentOnboarded = false
                                        store.userRole = ""
                                    }
                                    markRegistered(emailAddr)
                                    store.completeAuth(name: fullName.isEmpty ? "Apple User" : fullName, email: emailAddr)
                                }
                            }
                        case .failure(let err):
                            errorMessage = err.localizedDescription
                        }
                    }
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 44)
                    .clipShape(Capsule())
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        errorMessage = nil
                        mode = (mode == .signIn) ? .signUp : .signIn
                    }
                } label: {
                    if mode == .signIn {
                        Text("Don't have an account? **Sign up**")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    } else {
                        Text("Already have an account? **Log in**")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .background(AltiqBackground())
        .sheet(isPresented: Binding(
            get: { oauthProvider != nil },
            set: { if !$0 { oauthProvider = nil } }
        )) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Sign up with \(oauthProvider ?? "Account")")
                        .font(.title3.bold())
                    Text("Confirm your account details to continue.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    TextField("Full Name", text: $oauthName)
                        .padding(13)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    TextField(oauthProvider == "Apple" ? "name@icloud.com" : "name@gmail.com", text: $oauthEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(13)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        let cleanEmail = oauthEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanName = oauthName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard isValidEmail(cleanEmail) else { return }
                        let isNew = !registeredEmails.contains(cleanEmail.lowercased())
                        if isNew {
                            store.studentOnboarded = false
                            store.userRole = ""
                        }
                        markRegistered(cleanEmail)
                        oauthProvider = nil
                        store.completeAuth(name: cleanName.isEmpty ? "Student" : cleanName, email: cleanEmail)
                    } label: {
                        Text("Continue →")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.crimzon)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!isValidEmail(oauthEmail.trimmingCharacters(in: .whitespacesAndNewlines)))

                    Spacer()
                }
                .padding(20)
                .background(AltiqBackground())
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cancel") { oauthProvider = nil }
                            .foregroundStyle(Color.crimzon)
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
}

struct RoleGateView: View {
    @EnvironmentObject var store: BTDTStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    BTDTLogoMark(size: 20)
                    Text("Choose Your Workspace")
                        .font(.headline)
                    Spacer()
                    Button("Sign Out") { store.signOut() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 12)

                Text("Are you an incoming international student, or a BTDT mentor?")
                    .font(.title2.bold())

                Button {
                    store.selectRole("student")
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("INCOMING STUDENT")
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.crimzon)
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                            Spacer()
                            Image(systemName: "arrow.right")
                                .foregroundStyle(Color.crimzon)
                        }
                        Text("I am moving abroad to study")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("Match with verified seniors from \(store.homeCountry) at \(store.targetUniversity).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.crimzon.opacity(0.45), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    store.selectRole("mentor")
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("MENTOR")
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.12))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                            Spacer()
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.secondary)
                        }
                        Text("Been There, Done That Mentor")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("Verify your .edu / university email & Student ID to guide incoming students.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding()
        }
        .background(AltiqBackground())
    }

}

struct MentorVerifyView: View {
    @EnvironmentObject var store: BTDTStore
    @State private var eduEmail = ""
    @State private var languageInput = ""
    @State private var idUploaded = false
    @State private var selectedIDPhoto: PhotosPickerItem? = nil
    @State private var isUploadingID = false
    @State private var acceptedPolicy = false
    @State private var errorMsg: String? = nil

    private let homeCountries = ["India", "Brazil", "Turkey", "Nigeria", "China", "Vietnam", "Mexico", "South Korea", "Pakistan", "Egypt"]
    private var universities: [String] { UniversityCatalog.all.map(\.name) }
    private let allLanguages = ["English", "German", "Hindi", "Mandarin", "Spanish", "French", "Portuguese", "Turkish", "Italian", "Arabic", "Korean", "Japanese", "Polish"]

    private var languageSuggestions: [String] {
        let q = languageInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return allLanguages.filter { $0.localizedCaseInsensitiveContains(q) && !store.mentorLanguages.contains($0) }
    }

    private func addLanguage(_ lang: String) {
        let clean = lang.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        store.mentorLanguages.insert(clean.capitalized)
        languageInput = ""
    }

    private func isAcademicEmail(_ email: String) -> Bool {
        let lower = email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard lower.contains("@") else { return false }
        let academicMarkers = [".edu", ".ac."]
        let catalogCountrySuffixes = [".de", ".uk", ".ca", ".au", ".ch", ".nl", ".it", ".ie", ".pl", ".be"]
        return academicMarkers.contains(where: { lower.hasSuffix($0) || lower.contains($0 + ".") })
            || catalogCountrySuffixes.contains(where: { lower.hasSuffix($0) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Button("← Back") { store.userRole = "" }
                        .foregroundStyle(Color.crimzon)
                    Spacer()
                    Text("MENTOR VERIFICATION")
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(Color.crimzon)
                }
                .padding(.top, 12)

                Text("Verify your campus status")
                    .font(.title2.bold())
                Text("Only enrolled seniors and alumni can mentor incoming students on BTDT.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text("COLLEGE / HOST UNIVERSITY & HOME COUNTRY")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        HStack {
                            Text("Home Country")
                            Spacer()
                            Picker("Home Country", selection: $store.mentorHomeCountry) {
                                ForEach(homeCountries, id: \.self) { Text($0).tag($0) }
                            }
                            .tint(.crimzon)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        Divider()
                        HStack {
                            Text("Host University")
                            Spacer()
                            Picker("Host University", selection: $store.mentorUniversity) {
                                ForEach(universities, id: \.self) { Text($0).tag($0) }
                            }
                            .tint(.crimzon)
                            .onChange(of: store.mentorUniversity) { _, newUni in
                                if let match = UniversityCatalog.all.first(where: { $0.name == newUni }) {
                                    store.mentorHostCountry = match.country
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("LANGUAGES YOU KNOW")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField("Type a language (e.g. German)", text: $languageInput)
                                .autocorrectionDisabled()
                                .onSubmit { addLanguage(languageSuggestions.first ?? languageInput) }
                            Button("Add") {
                                addLanguage(languageSuggestions.first ?? languageInput)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(languageInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        if !languageSuggestions.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(languageSuggestions, id: \.self) { suggestion in
                                        Button("+ \(suggestion)") { addLanguage(suggestion) }
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(Color.crimzon.opacity(0.22))
                                            .foregroundStyle(Color.crimzon)
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(store.mentorLanguages).sorted(), id: \.self) { lang in
                                    HStack(spacing: 4) {
                                        Text(lang).font(.caption.weight(.semibold))
                                        Button { store.mentorLanguages.remove(lang) } label: {
                                            Image(systemName: "xmark.circle.fill").font(.caption2)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.crimzon)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("UNIVERSITY EMAIL (.EDU / .DE / .AC)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    TextField("e.g. aarav@tum.de", text: $eduEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(14)
                        .background(Color.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                PhotosPicker(selection: $selectedIDPhoto, matching: .images) {
                    VStack(spacing: 8) {
                        if isUploadingID {
                            ProgressView().tint(Color.crimzon)
                        } else {
                            Image(systemName: idUploaded ? "checkmark.seal.fill" : "camera.viewfinder")
                                .font(.largeTitle)
                                .foregroundStyle(idUploaded ? .green : Color.crimzon)
                        }
                        Text(isUploadingID ? "Uploading Student ID..." : (idUploaded ? "Student ID uploaded for review" : "Tap to upload Student ID or enrollment doc"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(18)
                    .background(Color.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(idUploaded ? Color.green : Color.crimzon.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: idUploaded ? [] : [6]))
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .onChange(of: selectedIDPhoto) { _, newItem in
                    guard let newItem else { return }
                    isUploadingID = true
                    Task {
                        do {
                            if let data = try await newItem.loadTransferable(type: Data.self) {
                                _ = try await SupabaseService.shared.uploadStudentID(imageData: data)
                                idUploaded = true
                                errorMsg = nil
                            }
                        } catch {
                            errorMsg = error.localizedDescription
                        }
                        isUploadingID = false
                    }
                }

                Toggle(isOn: $acceptedPolicy) {
                    Text("I agree to the Safe Student Protocol (no off-platform phone numbers, WhatsApp, or private payments).")
                        .font(.caption)
                }
                .tint(.crimzon)

                if let err = errorMsg {
                    Text(err)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }

                Button {
                    if !isAcademicEmail(eduEmail) {
                        errorMsg = "Please enter a valid university email (.edu, .de, .ac, etc.)."
                        return
                    }
                    if !idUploaded {
                        errorMsg = "Please attach your Student ID or enrollment document."
                        return
                    }
                    if !acceptedPolicy {
                        errorMsg = "You must accept the Safe Student Protocol to continue."
                        return
                    }
                    errorMsg = nil
                    store.mentorEduEmail = eduEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.mentorOnboarded = true
                    store.syncMentorOnboardingToSupabase()
                } label: {
                    Text("Enter Mentor Studio →")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .background(AltiqBackground())
        .onAppear {
            if let match = UniversityCatalog.all.first(where: { $0.name == store.mentorUniversity }) {
                store.mentorHostCountry = match.country
            }
        }
    }
}

struct StudentOnboardingView: View {
    @EnvironmentObject var store: BTDTStore
    @Environment(\.dismiss) private var dismiss
    var isEditingProfile: Bool = false
    @State private var selectedPhotoItem: PhotosPickerItem? = nil

    private let homeCountries: [String] = {
        let locale = Locale(identifier: "en_US")
        return Locale.Region.isoRegions
            .filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }
            .compactMap { locale.localizedString(forRegionCode: $0.identifier) }
            .sorted()
    }()
    private let stages = [
        ("Offer Letter Received", "Offer Letter", "checkmark.seal.fill"),
        ("Applying", "Applying", "doc.text.fill"),
        ("Just Exploring", "Exploring", "sparkles")
    ]

    private var unisInCountry: [UniversityOption] {
        UniversityCatalog.universities(in: store.targetCountry)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // Top Bar
                HStack {
                    if !isEditingProfile {
                        Button {
                            store.userRole = ""
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text("Back")
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    Spacer()
                    Text(isEditingProfile ? "MY PROFILE" : "ONBOARDING")
                        .font(.caption2.monospaced().weight(.bold))
                        .tracking(1.2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.crimzon.opacity(0.18))
                        .foregroundStyle(Color.crimzon)
                        .clipShape(Capsule())
                }
                .padding(.top, 6)

                // Profile & About Me Card (at top, matching Mentor Profile)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                if let data = store.studentPhotoData, let uiImg = UIImage(data: data) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 56, height: 56)
                                        .clipShape(Circle())
                                } else {
                                    Circle()
                                        .fill(Color.crimzon.opacity(0.22))
                                        .frame(width: 56, height: 56)
                                        .overlay(
                                            Text(String((store.userName.isEmpty ? "S" : store.userName).prefix(1)).uppercased())
                                                .font(.title3.bold())
                                                .foregroundStyle(Color.crimzon)
                                        )
                                }
                                Text("Edit")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.crimzon)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                        }
                        .buttonStyle(.plain)
                        .onChange(of: selectedPhotoItem) { _, newItem in
                            Task {
                                if let data = try? await newItem?.loadTransferable(type: Data.self) {
                                    await MainActor.run {
                                        store.saveStudentPhoto(data)
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.userName.isEmpty ? "Student" : store.userName)
                                .font(.headline)
                                .foregroundStyle(.white)
                            Text(store.studentStage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.crimzon)
                        }
                        Spacer()
                    }

                    Divider().overlay(Color.white.opacity(0.08))

                    TextField("About you (e.g. M.Sc. CS, Fall 2026 — looking for dorm & visa tips...)", text: $store.studentBio, axis: .vertical)
                        .font(.subheadline)
                        .lineLimit(2...4)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.cardSurface.opacity(0.75)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 0.8))

                // Route Glass Card
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("FROM")
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.white.opacity(0.5))
                            Menu {
                                ForEach(homeCountries, id: \.self) { country in
                                    Button(country) { store.homeCountry = country }
                                }
                            } label: {
                                HStack {
                                    Text(store.homeCountry)
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption2)
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 38)
                                .background(Color.white.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }

                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.crimzon)
                            .padding(.top, 28)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("PLANNING TO GO")
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.white.opacity(0.5))
                            Menu {
                                ForEach(UniversityCatalog.countries, id: \.self) { country in
                                    Button(country) {
                                        store.targetCountry = country
                                        if let first = UniversityCatalog.universities(in: country).first {
                                            store.targetUniversity = first.name
                                        }
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(store.targetCountry)
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.caption2)
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 38)
                                .background(Color.white.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }

                    Divider().overlay(Color.white.opacity(0.08))

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("UNIVERSITY")
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.white.opacity(0.5))
                            if store.universityUndecided {
                                Text("Undecided · Exploring \(store.targetCountry)")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            } else {
                                Menu {
                                    ForEach(unisInCountry) { uni in
                                        Button(uni.name) { store.targetUniversity = uni.name }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(store.targetUniversity)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(Color.crimzon)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.caption2)
                                            .foregroundStyle(Color.crimzon)
                                    }
                                }
                            }
                        }
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.25)) {
                                store.universityUndecided.toggle()
                            }
                        } label: {
                            Text(store.universityUndecided ? "Pick Uni" : "Undecided")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(store.universityUndecided ? Color.crimzon.opacity(0.22) : Color.white.opacity(0.08))
                                .foregroundStyle(store.universityUndecided ? Color.crimzon : .white.opacity(0.75))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.cardSurface.opacity(0.75)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 0.8))

                // Stage Horizontal Pills
                VStack(alignment: .leading, spacing: 8) {
                    Text("CURRENT STAGE")
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    HStack(spacing: 8) {
                        ForEach(stages, id: \.0) { value, label, icon in
                            let selected = store.studentStage == value
                            Button {
                                withAnimation(.spring(response: 0.25)) {
                                    store.studentStage = value
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: icon)
                                        .font(.caption2)
                                    Text(label)
                                        .font(.caption.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(selected ? Color.crimzon : Color.cardSurface.opacity(0.85))
                                .foregroundStyle(selected ? .white : .white.opacity(0.72))
                                .overlay(
                                    Capsule().stroke(selected ? Color.crimzon : Color.white.opacity(0.1), lineWidth: 0.8)
                                )
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Sleek Capsule CTA
                Button {
                    if store.universityUndecided {
                        store.targetUniversity = "Undecided (\(store.targetCountry))"
                    }
                    store.studentOnboarded = true
                    store.syncStudentOnboardingToSupabase()
                    if isEditingProfile {
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(isEditingProfile ? "Save Profile" : "Continue")
                            .font(.headline)
                        Image(systemName: "arrow.right")
                            .font(.subheadline.weight(.bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.crimzon)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .shadow(color: Color.crimzon.opacity(0.35), radius: 14, y: 6)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)

                if isEditingProfile {
                    Button("Sign Out", role: .destructive) {
                        dismiss()
                        store.signOut()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(AltiqBackground())
    }
}
