import CloudKit
import SwiftUI
import TasanCore

struct SettingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var editingMember: Member?
  @State private var isAddingChild = false
  @State private var isConfirmingLeave = false
  @State private var googleError: String?
  @State private var appleEnabled = false
  @State private var googleEnabled = false
  @State private var shareTitles = DeviceSettings.shareBusyTitles
  @State private var twoWay = true
  @State private var appleAccountID: String?
  @State private var hiddenCount = 0
  @AppStorage(DeviceSettings.hideInviteCardKey) private var hideInviteCard = false

  var body: some View {
    let state = model.state
    NavigationStack {
      Form {
        if let family = state.family {
          Section("Perhe") {
            TextField("Perheen nimi", text: Binding(get: { family.name }, set: { var f = family; f.name = $0; model.save(f) }))
            ForEach(state.members) { member in
              Button {
                editingMember = member
              } label: {
                HStack {
                  MemberAvatar(member: member, size: 30)
                  VStack(alignment: .leading) {
                    Text(member.name).foregroundColor(AppColor.textPrimary)
                    Text(roleText(member)).font(.caption).foregroundColor(AppColor.textSecondary)
                  }
                }
              }
            }
            Button("Lisää lapsi", systemImage: "plus") { isAddingChild = true }
          }

          if model.partner?.cloudUserID == nil && model.isOwner {
            Section {
              InviteButton { isLoading, action in
                Button(action: action) {
                  Label(isLoading ? String(localized: "Valmistellaan…") : String(localized: "Kutsu toinen aikuinen"), systemImage: "person.badge.plus")
                }
                .disabled(isLoading)
              }
              Toggle("Näytä kutsu etusivulla", isOn: Binding(get: { !hideInviteCard }, set: { hideInviteCard = !$0 }))
            } header: {
              Text("Toinen aikuinen")
            } footer: {
              Text("Tasan! toimii, kun molemmat näkevät saman listan. Kutsu lähtee iCloudin kautta viestinä, sähköpostina tai linkkinä.")
            }
          }

          Section {
            Toggle(
              "Ylläpitäjä voi siirtää vastuun suoraan",
              isOn: Binding(get: { family.adminDirectTransferEnabled }, set: { var f = family; f.adminDirectTransferEnabled = $0; model.save(f) })
            )
            .disabled(!model.isAdmin)
          } header: {
            Text("Vastuun siirto")
          } footer: {
            Text("Oletuksena vastaanottaja hyväksyy aina siirron. Päällä ollessaan ylläpitäjä voi valita siirtävänsä suoraan; siirto näkyy silti molemmille ja historiaan.")
          }

          Section("Perhepalaveri") {
            Toggle("Viikkopalaverin muistutus", isOn: Binding(get: { family.weeklyMeeting.enabled }, set: { var f = family; f.weeklyMeeting.enabled = $0; model.save(f) }))
            if family.weeklyMeeting.enabled {
              Picker("Päivä", selection: Binding(get: { family.weeklyMeeting.weekday }, set: { var f = family; f.weeklyMeeting.weekday = $0; model.save(f) })) {
                ForEach(1...7, id: \.self) { Text(DateText.weekdayName($0).capitalized(with: .current)).tag($0) }
              }
              DatePicker(
                "Kello",
                selection: Binding(
                  get: { Day.today().date(minutes: family.weeklyMeeting.minutes) },
                  set: {
                    let parts = Calendar.finnish.dateComponents([.hour, .minute], from: $0)
                    var f = family
                    f.weeklyMeeting.minutes = (parts.hour ?? 19) * 60 + (parts.minute ?? 0)
                    model.save(f)
                  }
                ),
                displayedComponents: .hourAndMinute
              )
            }
            Toggle("Kuukausipalaveri (kuun viimeinen sunnuntai)", isOn: Binding(get: { family.monthlyMeetingEnabled }, set: { var f = family; f.monthlyMeetingEnabled = $0; model.save(f) }))
          }
        }

        Section {
          Toggle("Apple-kalenteri", isOn: $appleEnabled)
            .onChange(of: appleEnabled) { _, on in
              Task {
                if on, !model.calendars.apple.isAuthorized {
                  appleEnabled = await model.calendars.apple.requestAccess()
                }
                model.calendars.appleEnabled = appleEnabled
                model.calendarSettingsChanged()
              }
            }
          if model.calendars.google.isSignedIn {
            Toggle("Google-kalenteri (\(model.calendars.google.accountEmail ?? String(localized: "kirjautunut")))", isOn: $googleEnabled)
              .onChange(of: googleEnabled) { _, on in
                model.calendars.googleEnabled = on
                model.calendarSettingsChanged()
              }
            Button("Kirjaudu ulos Googlesta", role: .destructive) {
              model.calendars.googleEnabled = false
              googleEnabled = false
              model.calendarSettingsChanged()
              model.calendars.google.signOut()
            }
          } else if model.calendars.google.isConfigured {
            Button("Yhdistä Google-kalenteri") {
              Task {
                do {
                  try await model.calendars.google.signIn()
                  model.calendars.googleEnabled = true
                  googleEnabled = true
                  model.calendarSettingsChanged()
                } catch {
                  googleError = error.localizedDescription
                }
              }
            }
          }
          if let googleError {
            Text(googleError).font(.caption).foregroundColor(AppColor.error)
          }
          if appleEnabled, model.calendars.apple.accounts().count > 1 {
            Picker("Tasan!-kalenterin tili", selection: $appleAccountID) {
              Text("Automaattinen (iCloud)").tag(String?.none)
              ForEach(model.calendars.apple.accounts()) { Text($0.title).tag(String?.some($0.id)) }
            }
            .onChange(of: appleAccountID) { _, id in
              guard id != model.calendars.apple.preferredAccountID else { return }
              model.calendars.moveAppleCalendar(toAccount: id)
              model.calendarSettingsChanged()
            }
          }
          if appleEnabled || googleEnabled {
            Toggle("Kalenterissa tehdyt muutokset Tasaniin", isOn: $twoWay)
              .onChange(of: twoWay) { _, on in
                model.calendars.twoWayEnabled = on
                model.calendarSettingsChanged()
              }
          }
          if hiddenCount > 0 {
            Button("Palauta kalenterista poistetut merkinnät (\(hiddenCount))") {
              model.calendars.restoreHidden()
              hiddenCount = 0
              model.calendarSettingsChanged()
            }
          }
          Toggle("Näytä menojeni nimet perheelle", isOn: $shareTitles)
            .onChange(of: shareTitles) { _, on in
              DeviceSettings.shareBusyTitles = on
              model.calendarSettingsChanged()
            }
        } header: {
          Text("Oma kalenteri")
        } footer: {
          Text("Lupa on henkilökohtainen: jokainen aikuinen yhdistää oman kalenterinsa omalla puhelimellaan. Tasan! kirjoittaa vain omaan Tasan!-kalenteriinsa ja lukee muita kalentereita päällekkäisyyksien ja perheen kalenterin vuoksi. Omiin tapahtumiisi se ei koske. Ilman nimiä toinen aikuinen näkee menosi vain merkinnällä Varattu.\n\nKun muutokset tuodaan, Tasan!-kalenterissa siirretty tai muokattu merkintä päivittää tehtävän, ja sinne lisäämäsi tapahtuma tulee omaksi tehtäväksesi. Merkinnän poistaminen kalenterista ei poista tehtävää perheeltä. Googlen tai Outlookin saat käyttöön lisäämällä tilin iPhonen asetuksiin (Kalenteri → Tilit) ja valitsemalla sen Tasan!-kalenterin tiliksi. Esimerkiksi Gmail-tilillä Tasan!-kalenteri näkyy myös Google-kalenterissa.")
        }

        if state.family != nil {
          Section {
            NavigationLink {
              SubscriptionsView()
            } label: {
              HStack {
                Label("Tilatut kalenterit", systemImage: "calendar.badge.plus")
                Spacer()
                if !state.subscriptions.isEmpty { Text(verbatim: "\(state.subscriptions.count)").foregroundColor(AppColor.textSecondary) }
              }
            }
          } footer: {
            Text("Urheiluseuran, koulun tai työpaikan kalenteri perheen kalenteriin.")
          }

          Section {
            NavigationLink {
              FamilyMemoryView()
            } label: {
              HStack {
                Label("Perheen muisti", systemImage: "brain.head.profile")
                Spacer()
                Badge(value: model.suggestedMemory.count)
              }
            }
          } footer: {
            Text("Ruokavaliot, allergiat, rutiinit ja mieltymykset. Tasan! oppii rutiinit itse ja käyttää muistia ehdotuksissa.")
          }
        }

        Section {
          Button {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
          } label: {
            LabeledContent("Kieli", value: AppLanguage.currentName)
          }
        } footer: {
          Text("Avaa iPhonen asetukset, joissa voit vaihtaa Tasanin kielen. Sovellus käynnistyy uudelleen valitulla kielellä.")
        }

        Section("Ilmoitukset") {
          Button("Salli muistutukset ja vastuupyynnöt") {
            Task { _ = await model.notifications.requestAuthorization() }
          }
        }

        ReminderSettingsSection()

        Section {
          Button(model.isOwner ? String(localized: "Poista perhe ja lopeta jakaminen") : String(localized: "Poistu perheestä"), role: .destructive) {
            isConfirmingLeave = true
          }
        } footer: {
          Text(verbatim: "Tasan! \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
        }
      }
      .navigationTitle("Asetukset")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Valmis") { dismiss() } }
      }
      .sheet(item: $editingMember) { MemberEditorView(member: $0, isNew: false) }
      .sheet(isPresented: $isAddingChild) {
        MemberEditorView(member: Member(name: "", colorHex: Member.palette[state.members.count % Member.palette.count], role: .child), isNew: true)
      }
      .confirmationDialog("Oletko varma?", isPresented: $isConfirmingLeave, titleVisibility: .visible) {
        Button(model.isOwner ? String(localized: "Poista perhe") : String(localized: "Poistu"), role: .destructive) {
          Task {
            await model.leaveFamily()
            dismiss()
          }
        }
      } message: {
        Text(model.isOwner ? String(localized: "Perheen tiedot poistetaan iCloudista molemmilta aikuisilta.") : String(localized: "Tiedot poistuvat tästä puhelimesta. Voit liittyä uudelleen kutsulla."))
      }
      .onAppear {
        appleEnabled = model.calendars.appleEnabled
        googleEnabled = model.calendars.googleEnabled
        twoWay = model.calendars.twoWayEnabled
        appleAccountID = model.calendars.apple.preferredAccountID
        hiddenCount = model.calendars.hiddenCount
      }
    }
  }

  private func roleText(_ member: Member) -> String {
    switch member.role {
    case .adminAdult: return String(localized: "Aikuinen, ylläpitäjä")
    case .adult: return member.cloudUserID == nil ? String(localized: "Aikuinen, ei vielä liittynyt") : String(localized: "Aikuinen")
    case .child:
      return [member.schoolClass.map { String(localized: "\($0) lk", comment: "School class, e.g. 3 lk") }, member.school]
        .compactMap { $0 }.joined(separator: ", ").nonEmpty ?? String(localized: "Lapsi")
    case .teen: return String(localized: "Teini")
    case .helper: return String(localized: "Apulainen")
    }
  }
}

/// This phone's own reminders: the morning summary, the evening look at tomorrow and the heads-up before events.
struct ReminderSettingsSection: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    @Bindable var model = model
    Section {
      Toggle("Aamun koonti päivän tehtävistä", isOn: $model.reminderSettings.dailyDigestEnabled)
      if model.reminderSettings.dailyDigestEnabled {
        DatePicker("Kello", selection: time($model.reminderSettings.dailyDigestMinutes), displayedComponents: .hourAndMinute)
      }
      Toggle("Illalla huomisen tehtävät", isOn: $model.reminderSettings.eveningPreviewEnabled)
      if model.reminderSettings.eveningPreviewEnabled {
        DatePicker("Kello", selection: time($model.reminderSettings.eveningPreviewMinutes), displayedComponents: .hourAndMinute)
      }
      Picker("Muistutus ennen menoa", selection: $model.reminderSettings.eventLeadMinutes) {
        ForEach(ReminderSettings.eventLeadChoices, id: \.self) { minutes in
          Text(minutes == 0 ? String(localized: "Ei muistutusta") : Self.duration(minutes)).tag(minutes)
        }
      }
    } header: {
      Text("Muistutukset")
    } footer: {
      Text("Koskee vain tätä puhelinta. Koonti tulee vain päivinä, joilla sinulla on tehtäviä. Ilman aamun koontia jokaisesta tehtävästä tulee oma muistutus klo 9.")
    }

    Section {
      Toggle("Siirrettyjen tehtävien seuranta", isOn: $model.reminderSettings.followUpEnabled)
      if model.reminderSettings.followUpEnabled {
        DatePicker("Kello", selection: time($model.reminderSettings.followUpMinutes), displayedComponents: .hourAndMinute)
      }
    } header: {
      Text("Seuranta")
    } footer: {
      Text("Kun saat tehtävän toiselta, muistutus tulee edellisenä iltana ja muutamana iltana, jos tehtävä jää kesken. Kun annat tehtävän toiselle, kuulet kun se on hoidettu, ja kerran, jos muistutukset eivät auttaneet.")
    }

    if !model.state.children.isEmpty {
      Section {
        Picker("Ilmoita minulle", selection: $model.reminderSettings.childChoreDelayMinutes) {
          ForEach(ReminderSettings.childChoreDelayChoices, id: \.self) { minutes in
            switch minutes {
            case -1: Text("Ei koskaan").tag(minutes)
            case 0: Text("Heti muistutusajan jälkeen").tag(minutes)
            default: Text("\(Self.duration(minutes)) muistutusajan jälkeen").tag(minutes)
            }
          }
        }
      } header: {
        Text("Lasten tekemättömät kotityöt")
      } footer: {
        Text("Lapsi näkee kotityön ensin omalla puhelimellaan. Jos se on yhä tekemättä, se nousee sinun Tänään-näkymääsi ja saat ilmoituksen. Ilman muistutusaikaa lähtökohta on klo 18.")
      }
    }
  }

  /// A minutes-after-midnight setting as a time for the DatePicker.
  private func time(_ minutes: Binding<Int>) -> Binding<Date> {
    Binding(
      get: { Day.today().date(minutes: minutes.wrappedValue) },
      set: {
        let parts = Calendar.finnish.dateComponents([.hour, .minute], from: $0)
        minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
      }
    )
  }

  /// "15 min", "1 h", "2 t" in the phone's language.
  private static func duration(_ minutes: Int) -> String {
    let formatter = DateComponentsFormatter()
    formatter.allowedUnits = [.hour, .minute]
    formatter.unitsStyle = .short
    return formatter.string(from: TimeInterval(minutes * 60)) ?? "\(minutes)"
  }
}

struct MemberEditorView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var member: Member
  @State private var hasBirthday: Bool
  @State private var birthday: Date
  @State private var hobbies: String
  @State private var isConfirmingDelete = false
  @State private var share: CKShare?
  @State private var isPreparingInvite = false
  let isNew: Bool

  init(member: Member, isNew: Bool) {
    self.isNew = isNew
    _member = State(initialValue: member)
    _hasBirthday = State(initialValue: member.birthday != nil)
    _birthday = State(initialValue: member.birthday?.date() ?? Calendar.current.date(byAdding: .year, value: -6, to: Date())!)
    _hobbies = State(initialValue: member.hobbies.joined(separator: ", "))
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Nimi", text: $member.name)
          ColorPickerRow(selection: $member.colorHex)
          Toggle("Syntymäpäivä", isOn: $hasBirthday)
          if hasBirthday {
            DatePicker("Päivä", selection: $birthday, displayedComponents: .date)
          }
        }
        if member.role.isAdult {
          Section {
            Picker("Ohjeet", selection: Binding(get: { member.preferredInstructionStyle }, set: { member.instructionStyle = $0 })) {
              ForEach(InstructionStyle.allCases, id: \.self) { style in
                Text(style.title).tag(style)
              }
            }
            TextField("Toiveet ohjeille, esim. kerro aina koot", text: optional(\.instructionNotes), axis: .vertical)
          } header: {
            Text("Kun \(member.name.isEmpty ? String(localized: "hän") : member.name) saa tehtävän")
          } footer: {
            Text(member.preferredInstructionStyle.explanation + " " + String(localized: "Tasan! kirjoittaa siirrettävän tehtävän askeleet tällä tyylillä."))
          }
        }
        if member.role == .child || member.role == .teen {
          Section {
            TextField("Vaatekoko, esim. 122", text: optional(\.clothingSize))
            TextField("Kenkäkoko, esim. 31", text: optional(\.shoeSize))
          } header: {
            Text("Koot")
          } footer: {
            Text("Vuosikello muistuttaa kokotarkistuksista ennen kausivaihtoja.")
          }
          Section("Koulu ja harrastukset") {
            TextField("Koulu tai päiväkoti", text: optional(\.school))
            TextField("Luokka tai ryhmä", text: optional(\.schoolClass))
            TextField("Harrastukset pilkulla erotettuna", text: $hobbies)
          }
          if !isNew {
            childInviteSection
          }
        }
        if !isNew && member.id != model.meID && member.role != .adminAdult {
          Section {
            Button("Poista jäsen", role: .destructive) { isConfirmingDelete = true }
          }
        }
      }
      .navigationTitle(isNew ? String(localized: "Uusi lapsi") : member.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Peru") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Tallenna") {
            member.birthday = hasBirthday ? Day(date: birthday) : nil
            member.hobbies = hobbies.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            model.save(member)
            model.refreshYearClock()
            dismiss()
          }
          .disabled(member.name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      .confirmationDialog("Poistetaanko \(member.name)?", isPresented: $isConfirmingDelete) {
        Button("Poista", role: .destructive) {
          model.delete(member)
          dismiss()
        }
      }
    }
  }

  /// The child's own phone: invite them to the family share, where they pick this profile.
  @ViewBuilder
  private var childInviteSection: some View {
    Section {
      if member.cloudUserID != nil {
        Label("\(member.name) on liittynyt omalla puhelimellaan", systemImage: "checkmark.circle.fill")
          .foregroundColor(AppColor.success)
      } else if model.isOwner {
        Button {
          isPreparingInvite = true
          Task {
            do {
              share = try await model.invitationShare()
            } catch {
              model.errorMessage = String(localized: "Kutsua ei voitu luoda: \(error.localizedDescription). Tarkista, että olet kirjautunut iCloudiin.")
            }
            isPreparingInvite = false
          }
        } label: {
          Label(isPreparingInvite ? String(localized: "Valmistellaan…") : String(localized: "Kutsu \(member.name) Tasaniin"), systemImage: "person.badge.plus")
        }
        .disabled(isPreparingInvite)
      } else {
        Text("Perheen perustaja voi kutsua lapsen omasta puhelimestaan.")
          .foregroundColor(AppColor.textSecondary)
      }
    } header: {
      Text("Lasten oma näkymä")
    } footer: {
      Text("Lähetä kutsu lapsen Apple ID:hen. Kun lapsi avaa linkin omassa puhelimessaan, hän valitsee Olen \(member.name). Lapsi näkee omat kotityönsä, läksynsä ja hänelle jaetut pakkauslistat.")
    }
    .sheet(item: Binding(get: { share.map(IdentifiedShare.init) }, set: { share = $0?.share })) { item in
      CloudSharingView(share: item.share, container: model.sync.container)
        .ignoresSafeArea()
    }
  }

  private func optional(_ keyPath: WritableKeyPath<Member, String?>) -> Binding<String> {
    Binding(
      get: { member[keyPath: keyPath] ?? "" },
      set: { member[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
    )
  }
}

extension String {
  var nonEmpty: String? { isEmpty ? nil : self }
}
