//
//  EventsView.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/29.
//

import SwiftUI

enum EventsDisplayMode: String, CaseIterable {
    case list
    case calendar
}

struct EventsView: View {

    @EnvironmentObject var eventDataManager: EventRepository
    @EnvironmentObject var eventDuplicator: EventDuplicator
    @EnvironmentObject var transactionDataManager: TransactionRepository
    @EnvironmentObject var productRepository: ProductRepository
    @EnvironmentObject var qrCodeRepository: QRCodeRepository
    @StateObject private var eventsVM = EventsViewModel()
    @StateObject private var calendarVM = EventsCalendarViewModel()
    @AppStorage("selectedLanguage") private var selectedLanguage = "zh-Hant"

    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool
    @State private var showAddEventSheet = false
    @State private var editingEvent: EventModel? = nil
    @State private var eventToDelete: EventModel? = nil
    @State private var showDeleteConfirmation = false
    @State private var showBatchDeleteConfirmation = false
    @State private var selectedEvent: EventModel? = nil
    @State private var exportingEvent: EventModel? = nil
    // 改價提醒：編輯表單關閉後（sheet onDismiss）才顯示，避免提醒被關閉中的表單吞掉
    @State private var pendingRepriceEvent: EventModel? = nil
    @State private var repriceReminderEvent: EventModel? = nil

    private var displayedEvents: [EventModel] {
        eventsVM.sortedFilteredEvents(by: searchText, from: eventsVM.events)
    }

    private var ongoingEvents: [EventModel] {
        displayedEvents.filter { $0.status(now: eventsVM.now()) == .ongoing }
    }

    private var upcomingEvents: [EventModel] {
        displayedEvents.filter { $0.status(now: eventsVM.now()) == .upcoming }
    }

    private var completedEvents: [EventModel] {
        displayedEvents.filter { $0.status(now: eventsVM.now()) == .completed }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                segmentedControl

                switch eventsVM.displayMode {
                case .list:
                    listContent
                case .calendar:
                    EventsCalendarView(
                        calendarVM: calendarVM,
                        events: eventsVM.events,
                        summary: eventsVM.summary(for:),
                        onSelectEvent: { event in
                            selectedEvent = event
                        },
                        onDuplicate: { event in
                            eventsVM.startDuplicateEvent(event)
                        },
                        onEdit: { event in
                            editingEvent = event
                        },
                        onDelete: { event in
                            eventToDelete = event
                            showDeleteConfirmation = true
                        },
                        onExport: { event in
                            exportingEvent = event
                        }
                    )
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                isSearchFocused = false
            }

            if !eventsVM.isSelectionMode && !isSearchFocused {
                FloatingActionButton(systemImage: "plus") {
                    showAddEventSheet = true
                }
            }
        }
        .background(DesignSystem.ColorToken.paper)
        .navigationTitle(String.localized("eventsPageTitle"))
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if eventsVM.isSelectionMode {
                    Button("commonCancel") {
                        eventsVM.exitSelectionMode()
                    }
                }
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                if !eventsVM.isSelectionMode {
                    NavigationLink {
                        MyView()
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .simultaneousGesture(TapGesture().onEnded {
                        isSearchFocused = false
                    })
                }
            }
        }
        .navigationDestination(item: $selectedEvent) { event in
            EventWorkspaceView(
                event: event,
                initialTab: eventsVM.defaultWorkspaceTab(for: event)
            )
        }
        .animation(.easeInOut(duration: 0.3), value: eventsVM.isSelectionMode)
        .onAppear {
            // 從場次頁以外的頁面返回時（下一頁、設定頁等），一律收起鍵盤
            isSearchFocused = false
            eventsVM.updateDataManagers(
                eventRepository: eventDataManager,
                eventDuplicator: eventDuplicator,
                transactionDataManager: transactionDataManager,
                productRepository: productRepository
            )
            eventsVM.load()
        }
        .sheet(isPresented: $showAddEventSheet) {
            NavigationStack {
                AddEventView(onSave: { newEvent, categories in
                    eventsVM.addEvent(newEvent, categories: categories)
                    showAddEventSheet = false
                })
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingEvent, onDismiss: {
            if let event = pendingRepriceEvent {
                pendingRepriceEvent = nil
                repriceReminderEvent = event
            }
        }) { event in
            NavigationStack {
                AddEventView(eventToEdit: event, categories: eventsVM.categories(for: event), onSave: { updateEvent, categories in
                    eventsVM.updateEvent(updateEvent, categories: categories)
                    editingEvent = nil
                }, onRepriceReminder: { updated in
                    pendingRepriceEvent = updated
                })
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .alert("eventsDeleteConfirmTitle", isPresented: $showDeleteConfirmation, presenting: eventToDelete) { event in
            Button("commonDelete", role: .destructive) {
                eventsVM.deleteEvent(event)
            }
            Button("commonCancel", role: .cancel) { }
        } message: { event in
            Text(verbatim: eventsVM.deleteMessage(for: event))
        }
        .alert("eventsDeleteBatchTitle \(eventsVM.selectedCount)", isPresented: $showBatchDeleteConfirmation) {
            Button("commonDelete", role: .destructive) {
                eventsVM.deleteSelectedEvents()
            }
            Button("commonCancel", role: .cancel) { }
        } message: {
            Text("eventsDeleteBatchMessage")
        }
        .sheet(isPresented: $eventsVM.showDuplicateEventDialog) {
            duplicateEventView
        }
        // 這個場次已和其他手機共用，對方手機上還是舊價格。要現在重新傳給對方嗎？
        .alert(
            "repriceReminderMessage",
            isPresented: Binding(
                get: { repriceReminderEvent != nil },
                set: { if !$0 { repriceReminderEvent = nil } }
            ),
            presenting: repriceReminderEvent
        ) { event in
            // 重新匯出
            Button("repriceReminderExport") { exportingEvent = event }
            // 稍後
            Button("repriceReminderLater", role: .cancel) { }
        }
        .sheet(item: $exportingEvent) { event in
            ExportEventView(event: event, qrCodes: qrCodeRepository.qrCodes)
        }
    }

    // MARK: - Search Bar

    private var searchBar: some View {
        HStack(spacing: DesignSystem.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(DesignSystem.ColorToken.muted)

            TextField(String.localized("eventsSearchPrompt"), text: $searchText)
                .font(DesignSystem.Typography.body)
                .focused($isSearchFocused)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, DesignSystem.Spacing.xs)
        .background(DesignSystem.ColorToken.quietFill)
        .clipShape(RoundedRectangle(cornerRadius: DesignSystem.Radius.sm))
        .padding(.horizontal, DesignSystem.Spacing.md)
        .padding(.top, DesignSystem.Spacing.xs)
    }

    // MARK: - Segmented Control

    private var segmentedControl: some View {
        Picker("", selection: $eventsVM.displayMode) {
            Text("eventsDisplayList").tag(EventsDisplayMode.list)
            Text("eventsDisplayCalendar").tag(EventsDisplayMode.calendar)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, DesignSystem.Spacing.md)
        .padding(.vertical, DesignSystem.Spacing.sm)
    }

    // MARK: - List Content

    private var listContent: some View {
        VStack(spacing: 0) {
            searchBar

            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if displayedEvents.isEmpty {
                            emptyStateContent
                        } else {
                            eventSections
                        }
                    }
                    .padding(.horizontal, DesignSystem.Spacing.md)
                    // 底部留白：選取模式下避開動作列，一般模式下避開右下角 FAB
                    .padding(.bottom, eventsVM.isSelectionMode ? 70 : DesignSystem.Spacing.lg * 3)
                }

                if eventsVM.isSelectionMode {
                    selectionActionBar
                }
            }
        }
    }

    // MARK: - Empty State

    @ViewBuilder
    private var emptyStateContent: some View {
        if searchText.isEmpty {
            EmptyStateView(
                systemImage: "calendar.badge.plus",
                title: String.localized("eventsEmptyTitle"),
                message: String.localized("eventsEmptyMessage")
            )
        } else {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: String.localized("eventsSearchEmptyTitle"),
                message: String.localized("eventsSearchEmptyMessage \(searchText)")
            )
        }
    }

    // MARK: - Event Sections

    private var eventSections: some View {
        let sections: [(key: String, title: LocalizedStringKey, data: [EventModel])] = [
            ("today", "eventsSectionToday", ongoingEvents),
            ("upcoming", "eventsSectionUpcoming", upcomingEvents),
            ("past", "eventsSectionPast", completedEvents),
        ].filter { !$0.data.isEmpty }

        return VStack(spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.element.key) { index, section in
                eventSection(title: section.title, events: section.data, isFirst: index == 0)
            }
        }
    }

    private func eventSection(title: LocalizedStringKey, events: [EventModel], isFirst: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            Text(title)
                .font(DesignSystem.Typography.title2)
                .foregroundColor(DesignSystem.ColorToken.ink)
                .padding(.top, isFirst ? DesignSystem.Spacing.md : DesignSystem.Spacing.lg)

            ForEach(events) { event in
                HStack(spacing: DesignSystem.Spacing.sm) {
                    if eventsVM.isSelectionMode {
                        Image(systemName: eventsVM.selectedEventIds.contains(event.id)
                              ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundColor(eventsVM.selectedEventIds.contains(event.id)
                                             ? DesignSystem.ColorToken.ink : DesignSystem.ColorToken.muted)
                    }

                    eventCard(event, style: eventsVM.isSelectionMode ? .simple : .standard)
                }
                .onTapGesture {
                    isSearchFocused = false
                    if eventsVM.isSelectionMode {
                        eventsVM.toggleSelection(eventId: event.id)
                    } else {
                        selectedEvent = event
                    }
                }
                .onLongPressGesture {
                    if !eventsVM.isSelectionMode {
                        isSearchFocused = false
                        eventsVM.enterSelectionMode()
                        eventsVM.toggleSelection(eventId: event.id)
                    }
                }
            }
        }
    }

    // MARK: - Selection Action Bar

    private var selectionActionBar: some View {
        HStack {
            Button {
                if eventsVM.isAllSelected(events: displayedEvents) {
                    eventsVM.deselectAll()
                } else {
                    eventsVM.selectAll(events: displayedEvents)
                }
            } label: {
                Text(eventsVM.isAllSelected(events: displayedEvents)
                     ? String.localized("eventsDeselectAll") : String.localized("eventsSelectAll"))
                    .padding(.vertical, DesignSystem.Spacing.xs)
                    .padding(.horizontal, DesignSystem.Spacing.sm)
                    .contentShape(Rectangle())
            }
            .disabled(displayedEvents.isEmpty)

            Spacer()

            Button {
                showBatchDeleteConfirmation = true
            } label: {
                Text("eventsDeleteCount \(eventsVM.selectedCount)")
                    .foregroundColor(eventsVM.isDeleteButtonDisabled
                                     ? DesignSystem.ColorToken.muted : DesignSystem.ColorToken.alertRed)
                    .padding(.vertical, DesignSystem.Spacing.xs)
                    .padding(.horizontal, DesignSystem.Spacing.sm)
                    .contentShape(Rectangle())
            }
            .disabled(eventsVM.isDeleteButtonDisabled)
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, DesignSystem.Spacing.sm)
        .frame(maxWidth: .infinity)
        .background(DesignSystem.ColorToken.cardSurface)
        .contentShape(Rectangle())
    }

    // MARK: - Event Card

    @ViewBuilder
    private func eventCard(_ event: EventModel, style: EventCardStyle) -> some View {
        let summary = eventsVM.summary(for: event)
        switch style {
        case .standard:
            EventCardView(
                event: event,
                style: .standard,
                transactionCount: summary.count,
                transactionTotal: summary.total,
                onDuplicate: {
                    isSearchFocused = false
                    eventsVM.startDuplicateEvent(event)
                },
                onEdit: {
                    isSearchFocused = false
                    editingEvent = event
                },
                onDelete: {
                    isSearchFocused = false
                    eventToDelete = event
                    showDeleteConfirmation = true
                },
                onExport: {
                    isSearchFocused = false
                    exportingEvent = event
                }
            )
        case .simple:
            EventCardView(
                event: event,
                style: .simple,
                transactionCount: summary.count,
                transactionTotal: summary.total
            )
        }
    }

    // MARK: - Duplicate Event Sheet

    @ViewBuilder
    private var duplicateEventView: some View {
        NavigationStack {
            Form {
                TextField("eventsDuplicateNameLabel", text: $eventsVM.duplicateEventName)
                    .onChange(of: eventsVM.duplicateEventName) {
                        eventsVM.onEventNameChanged()
                    }

                Section {
                    Picker("eventsDuplicateTypeLabel", selection: $eventsVM.duplicateEventDateType) {
                        Text("eventsDateTypeSingle").tag(EventDateType.single)
                        Text("eventsDateTypeMulti").tag(EventDateType.multi)
                        Text("eventsDateTypePermanent").tag(EventDateType.permanent)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: eventsVM.duplicateEventDateType) { _, newType in
                        if newType == .multi {
                            eventsVM.duplicateEventEndDate = EventDateRules.defaultEndDate(
                                for: .multi, start: eventsVM.duplicateEventDate
                            ) ?? eventsVM.duplicateEventDate
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))

                Section {
                    switch eventsVM.duplicateEventDateType {
                    case .single:
                        DatePicker("eventsDuplicateDate", selection: $eventsVM.duplicateEventDate, displayedComponents: .date)

                    case .multi:
                        DatePicker("eventsDuplicateStartDate", selection: $eventsVM.duplicateEventDate, displayedComponents: .date)
                            .onChange(of: eventsVM.duplicateEventDate) { _, newStartDate in
                                if eventsVM.duplicateEventEndDate <= newStartDate {
                                    eventsVM.duplicateEventEndDate = EventDateRules.defaultEndDate(
                                        for: .multi, start: newStartDate
                                    ) ?? newStartDate
                                }
                            }

                        DatePicker(
                            "eventsDuplicateEndDate",
                            selection: $eventsVM.duplicateEventEndDate,
                            in: eventsVM.duplicateEndDateRange,
                            displayedComponents: .date
                        )

                        HStack {
                            Image(systemName: "info.circle")
                                .foregroundColor(DesignSystem.ColorToken.muted)
                                .font(DesignSystem.Typography.caption)
                            Text("eventsDuplicateMultiDayLimit")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }

                    case .permanent:
                        DatePicker("eventsDuplicateStartDate", selection: $eventsVM.duplicateEventDate, displayedComponents: .date)

                        HStack {
                            Image(systemName: "infinity")
                                .foregroundColor(DesignSystem.ColorToken.muted)
                            Text("eventsDuplicatePermanentHint")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }
                    }
                }
            }
            .navigationTitle("eventsDuplicateTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("commonCancel") {
                        eventsVM.cancelDuplicateEvent()
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("commonConfirm") {
                        eventsVM.confirmDuplicateEvent()
                    }
                    .disabled(eventsVM.isDuplicateButtonDisabled)
                }
            }
        }
        .presentationDetents([.fraction(0.55)])
    }
}
