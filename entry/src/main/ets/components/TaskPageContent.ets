import { localizedText } from '../ui/LocalizedText'
import { showDangerousConfirmation } from './controls/DangerousConfirmation'
import { AppDataManager } from '../services/AppDataManager'
import { PageNavigator } from '../services/PageNavigator'
import { DataSetManager, DataSet } from '../services/DataSetManager'
import { TaskInlineSession } from '../services/TaskInlineService'
import { NotificationEmptyState } from '../components/NotificationEmptyState'
import { CoreNotificationsView } from '../components/CoreNotificationsView'
import { NotificationManager } from '../services/NotificationManager'
import { taskRenderKey } from '../ui/TaskPresentation'
import { AppShell } from '../components/AppShell'
import { EmptyState } from '../components/controls/EmptyState'
import { TaskSwipeItem } from '../components/TaskSwipeItem'
import { MemoListItem } from '../components/MemoListItem'
import { TodayTaskList } from '../components/TodayTaskList'
import { PlannedTaskList } from '../components/PlannedTaskList'
import { TaskSelectionToolbar } from './TaskSelectionToolbar'
import { TaskSelectionController } from '../ui/TaskSelectionController'
import { RegionProjectFilter } from '../components/RegionProjectFilter'
import { LogbookTaskList } from '../components/LogbookTaskList'
import { TaskTagFilter } from '../components/TaskTagFilter'
import { RegionOrderSheet, RegionOrderSheetController } from '../components/editors/RegionOrderSheet'
import { PopupMenuItem } from '../components/controls/PopupMenu'
import { RegionOrderService } from '../services/RegionOrderService'
import { RegionOrder, OrderRegion, regionOrderCatalog, regionOrderFromDraft, orderTodaySections, todayVisibleRegionKeys } from '../ui/RegionOrderPresentation'
import { TaskRightSwipeAction, TaskLongPressAction, taskPageActionPolicy } from '../ui/TaskActionPresentation'
import { overviewTitle, TaskView } from '../services/TaskViewQueries'
import { CoreBridgeError, CoreTask, coreErrorMessage } from '../services/NativeCoreService'
import { UiColor } from '../ui/Theme'
import { TodaySection, TodayTimedTaskItem, todayLayout, anytimeSections, sameTodaySections, sameTodayTimedItems } from '../ui/TodayPresentation'
import { PlannedGroup, plannedGroups, plannedRegionOptions, samePlannedGroups } from '../ui/PlannedPresentation'
import { TaskRegionData } from '../ui/TaskRegionPresentation'
import { LogbookGroup, logbookGroups } from '../ui/LogbookPresentation'
import { filterTasksByTags, reconcileTaskTags, taskTagOptions, TaskTagSelection } from '../ui/TaskTagFilterPresentation'

@Component
export struct TaskPageContent {
  private dataManager: DataSetManager | undefined = undefined
  private tasksDataSet: DataSet | undefined = undefined
  private priorityDataSet: DataSet | undefined = undefined
  private rangeDataSet: DataSet | undefined = undefined
  private targetDataSet: DataSet | undefined = undefined
  private orderFilesDataSet: DataSet | undefined = undefined
  private stops: (() => void)[] = []
  @State pageReady: boolean = false
  @State repositoryReady: boolean = false
  private taskDataSet(): DataSet { return this.view === 'planned' && !this.selectedPlanRegion ? this.rangeDataSet! : this.tasksDataSet! }

  @StorageLink('taskChecklistDragging') checklistDragging: boolean = false
  private listScroller: ListScroller = new ListScroller()
  @Prop view: TaskView = 'today'
  @Prop pageRoute: string = 'pages/Today'
  @Prop enableRuningFilter: boolean = false
  // 长按浮动工具栏能力；默认空数组不启用，由页面独立配置。
  @Prop longPressActions: TaskLongPressAction[] = []
  @State showNotifications: boolean = false
  private stopNotifications: (() => void) | undefined = undefined
  @State tasks: CoreTask[] = []
  @State visibleTasks: CoreTask[] = []
  @State priorityOrder: string[] = []
  @State tagOptions: string[] = []
  @State tagGroups: string[][] = []
  @State selectedTags: string[] = []
  @State includeUntagged: boolean = false
  @State runningOnly: boolean = false
  @State sections: TodaySection[] = []
  @State timedItems: TodayTimedTaskItem[] = []
  @State todayRegionKeys: string[] = []
  @State orderCatalog: OrderRegion[] = []
  @State regionOrder: RegionOrder | null = null
  @State orderSheetOpen: boolean = false
  @State orderSaving: boolean = false
  @State orderReadError: string = ''
  private orderLoaded: boolean = false
  private orderActive: boolean = false
  private orderController: RegionOrderSheetController = new RegionOrderSheetController()
  @State selection: TaskSelectionController = new TaskSelectionController()
  private stopExternalGuard: (() => void) | undefined = undefined
  private stopBackHandler: (() => void) | undefined = undefined
  @State planGroups: PlannedGroup[] = []
  @State planRegionOptions: TaskRegionData[] = []
  @State selectedPlanRegion: TaskRegionData | null = null
  @State logbookTaskGroups: LogbookGroup[] = []
  @State referenceTime: number = Date.now()
  @State loading: boolean = true
  @State message: string = ''
  @State needsConfiguration: boolean = false
  @State @Watch('drawerChanged') drawerOpen: boolean = false
  @State deletingMemo: boolean = false
  @StorageLink('taskInlineActive') @Watch('pageInlineChanged') pageInlineActive: string = ''
  private pageLayoutDeferred: boolean = false

  aboutToAppear() {
    this.stopNotifications = NotificationManager.watchVisibility(visible => { this.showNotifications = visible })
    this.stopBackHandler = PageNavigator.shared.watchBackHandler(this.pageRoute, (): boolean => this.consumeBack())
    if (this.supportsBatchActions()) this.stopExternalGuard = PageNavigator.shared.watchExternalLeaveGuard((): boolean =>
      !this.selection.busy && !this.selection.starting)
    this.orderActive = true
    if (this.view === 'today') this.loadRegionOrder()
    this.loadTasks()
  }

  onPageShow() {
    this.loadTasks()
  }

  aboutToDisappear() {
    this.stopNotifications?.()
    this.stopNotifications = undefined
    this.stopBackHandler?.(); this.stopBackHandler = undefined
    this.stopExternalGuard?.(); this.stopExternalGuard = undefined
    this.selection.close()
    this.orderActive = false
    for (const stop of this.stops) stop()
    this.stops = []
    if (this.view === 'planned') this.selectedPlanRegion = null
    this.dataManager = undefined
  }

  drawerChanged(): void {
    if (this.supportsBatchActions() && this.drawerOpen && !this.selection.busy) this.selection.reset()
  }

  private consumeBack(): boolean {
    if (this.supportsBatchActions()) {
      if (this.selection.busy || this.selection.starting) return true
      if (this.selection.pendingAction) { this.selection.cancelPopup(); return true }
      if (this.selection.selecting) { this.selection.reset(); return true }
    }
    if (this.orderSheetOpen) { this.orderController.requestClose(); return true }
    if (TaskInlineSession.active()) { TaskInlineSession.end(!AppStorage.get<boolean>('taskInlineTyping')); return true }
    if (this.drawerOpen) { this.drawerOpen = false; return true }
    return false
  }

  supportsBatchActions(): boolean { return taskPageActionPolicy(this.view).bulkOperations.length > 0 }

  supportsTagFilter(): boolean {
    return this.view === 'today' || this.view === 'anytime' || this.view === 'waiting' || this.view === 'someday' || this.view === 'memo'
  }

  rightSwipeAction(): TaskRightSwipeAction | undefined {
    return this.view === 'memo' ? undefined : taskPageActionPolicy(this.view).rightSwipeAction
  }

  confirmDeleteMemo(task: CoreTask) {
    if (this.deletingMemo || !this.pageReady) return
    showDangerousConfirmation(this.getUIContext(), { title: localizedText($r('app.string.text_remove_this_memo')), message: localizedText($r('app.string.text_will_be_moved_to_the_waste_paper'), String(task.heading)),
      confirmLabel: localizedText($r('app.string.text_delete')), onConfirm: (): void => { this.deleteMemo(task) } })
  }

  async deleteMemo(task: CoreTask) {
    if (this.deletingMemo || !this.pageReady) return
    this.deletingMemo = true
    try {
      await this.taskDataSet().removeTask(task.id)
    } catch (e) {
      try {
        this.getUIContext().getPromptAction().showToast({ message: coreErrorMessage(e as CoreBridgeError), duration: 3000 })
      } catch (error) { console.error('显示备忘删除错误提示失败') }
    } finally { this.deletingMemo = false }
  }

  @Builder
  memoDeleteAction(task: CoreTask) {
    Row() {
      Button({ type: ButtonType.Circle }) {
        Image($r('app.media.ui_delete')).width(24).height(24)
      }.width(44).height(44).padding(0).backgroundColor('#513A40').enabled(!this.deletingMemo)
        .accessibilityText($r('app.string.text_delete_note')).onClick((): void => { this.confirmDeleteMemo(task) })
    }.height('100%').padding({ left: 8, right: 16 })
  }

  applyTagFilter(selection: TaskTagSelection, runningOnly: boolean = false) {
    this.selectedTags = selection.tags
    this.includeUntagged = selection.includeUntagged
    this.runningOnly = this.enableRuningFilter && runningOnly
    this.visibleTasks = this.supportsTagFilter() ? filterTasksByTags(this.tasks, selection, this.tagGroups, this.runningOnly) : this.tasks
    const layout = this.view === 'today' ? todayLayout(this.visibleTasks, this.priorityOrder, new Date(this.referenceTime)) : null
    const keyOf = (task: CoreTask): string => this.taskDataSet().taskKey(task.id) ?? task.id
    if (!layout || !this.dataManager || !sameTodayTimedItems(this.timedItems, layout.timedItems, keyOf)) this.timedItems = layout?.timedItems ?? []
    const sections = layout ? orderTodaySections(layout.sections, this.regionOrder) : ((this.view === 'anytime' || this.view === 'waiting') ? anytimeSections(this.visibleTasks) : [])
    if (!this.dataManager || !sameTodaySections(this.sections, sections, keyOf)) this.sections = sections
    if (layout) this.todayRegionKeys = todayVisibleRegionKeys(sections, layout.timedItems.length > 0, this.regionOrder)
  }

  async loadRegionOrder(): Promise<void> {
    try {
      const order = await RegionOrderService.load(this.getUIContext().getHostContext()!)
      if (!this.orderActive) return
      this.regionOrder = order; this.orderReadError = ''; this.orderLoaded = true
      this.applyPageSnapshot()
    } catch (error) {
      if (this.orderActive) { this.orderReadError = coreErrorMessage(error as CoreBridgeError); this.orderLoaded = false }
    }
  }

  todayActions(): PopupMenuItem[] {
    return this.view === 'today' ? [{ title: localizedText($r('app.string.text_sort')), icon: $r('app.media.ui_sort'), disabled: !this.pageReady,
      action: (): void => { this.openRegionOrder() } }] : []
  }

  async openRegionOrder(): Promise<void> {
    if (this.orderSheetOpen || this.orderSaving || !this.pageReady || !await TaskInlineSession.end(true)) return
    if (!this.orderLoaded) await this.loadRegionOrder()
    if (!this.orderFilesDataSet?.isReady() || this.orderFilesDataSet.error) {
      try { this.getUIContext().getPromptAction().showToast({ message: localizedText($r('app.string.text_classes_and_items_are_not_yet_read')) }) }
      catch (_) { console.error('显示分区读取提示失败') }
      return
    }
    this.applyPageSnapshot()
    this.orderSheetOpen = true
  }

  async saveRegionOrder(draft: OrderRegion[], reset: boolean): Promise<void> {
    if (!this.orderFilesDataSet?.isReady() || this.orderFilesDataSet.error) throw new Error(localizedText($r('app.string.text_classes_and_items_are_not_yet_read')))
    const order = reset ? null : regionOrderFromDraft(draft, this.orderCatalog)
    await RegionOrderService.save(this.getUIContext().getHostContext()!, order)
    if (!this.orderActive) return
    this.regionOrder = order; this.orderReadError = ''; this.orderLoaded = true
    this.applyPageSnapshot()
  }

  @Builder
  regionOrderSheet() {
    RegionOrderSheet({ catalog: this.orderCatalog, initialOrder: this.regionOrder, readError: this.orderReadError,
      visible: $orderSheetOpen, busy: $orderSaving, controller: this.orderController,
      save: async (draft: OrderRegion[], reset: boolean): Promise<void> => { await this.saveRegionOrder(draft, reset) } })
  }

  async selectPlanRegion(region: TaskRegionData | null): Promise<void> {
    if (this.selection.selecting || this.selection.blocked()) return
    if (!await TaskInlineSession.end(true)) return
    this.selectedPlanRegion = region
    if (region) await AppDataManager.shared(this.getUIContext().getHostContext()!).selectPlannedRegion(region)
    this.applyPageSnapshot()
  }

  async loadTasks() {
    if (!this.dataManager) {
      const view = this.view
      const app = AppDataManager.shared(this.getUIContext().getHostContext()!)
      this.dataManager = app.manager
      this.tasksDataSet = view === 'planned' ? app.dataSet('plannedFiltered') : app.taskDataSet(view)
      this.stops.push(this.tasksDataSet.subscribe((): void => { this.applyPageSnapshot() }))
      if (view === 'someday') {
        this.selection.connect(this.taskDataSet(), (): CoreTask[] => this.visibleTasks,
          () => taskPageActionPolicy(this.view).bulkOperations, (): boolean => this.pageReady,
          this.listScroller, (): void => { this.applyPageSnapshot() })
      }
      if (view === 'today') {
        this.orderFilesDataSet = this.dataManager.dataSet('categories')
        this.stops.push(this.orderFilesDataSet.subscribe((): void => { this.applyPageSnapshot() }))
        this.priorityDataSet = this.dataManager.dataSet('todayPriority')
        this.stops.push(this.priorityDataSet.subscribe((): void => {
          const data = this.priorityDataSet?.data
          this.priorityOrder = data?.type === 'task' ? data.result.tasks.map(task => task.id) : []
          this.applyPageSnapshot()
        }))
      }
      if (view === 'planned') {
        this.rangeDataSet = this.dataManager.dataSet('planned')
        this.stops.push(this.rangeDataSet.subscribe((): void => { this.applyPageSnapshot() }))
      }
      if (view === 'memo' || view === 'someday') {
        this.targetDataSet = this.dataManager.dataSet(`${view}File`)
        this.stops.push(this.targetDataSet.subscribe((): void => { this.applyPageSnapshot() }))
      }
    }
    if (this.tasksDataSet?.data) {
      const priority = this.priorityDataSet?.data
      if (priority?.type === 'task') this.priorityOrder = priority.result.tasks.map(task => task.id)
      this.applyPageSnapshot()
    }
    try {
      await this.dataManager.start()
      const priority = this.priorityDataSet?.data
      if (priority?.type === 'task') this.priorityOrder = priority.result.tasks.map(task => task.id)
      this.applyPageSnapshot()
    }
    catch (error) { this.loading = false; this.message = (error as Error).message }
  }

  pageInlineChanged(): void {
    if (!this.pageInlineActive && this.pageLayoutDeferred) {
      this.pageLayoutDeferred = false
      this.applyPageSnapshot()
    }
  }

  applyPageSnapshot(): void {
    this.pageReady = this.taskDataSet()?.isReady() ?? false
    if (this.supportsBatchActions() && (this.selection.selecting || this.selection.busy)) return
    if (TaskInlineSession.active()) { this.pageLayoutDeferred = true; return }
    if (this.view === 'planned') {
      const range = this.rangeDataSet?.data
      this.planRegionOptions = plannedRegionOptions(range?.type === 'task' ? range.result.tasks : [])
      if (this.rangeDataSet?.isReady() && this.selectedPlanRegion && !this.planRegionOptions.some(region => region.key === this.selectedPlanRegion?.key)) {
        this.selectedPlanRegion = null
      }
    }
    const dataSet = this.taskDataSet()
    if (!dataSet) return
    const data = dataSet.data, target = this.targetDataSet?.data
    const file = target?.type === 'file' ? target.result[0] : undefined
    this.message = dataSet.error || this.targetDataSet?.error || this.rangeDataSet?.error || this.priorityDataSet?.error || ''
    this.loading = !this.message && (!data || (!!this.targetDataSet && !target))
    this.needsConfiguration = (this.view === 'memo' || this.view === 'someday') && !!target && !file
    this.tasks = data?.type === 'task' ? data.result.tasks : []
    if (this.view === 'today') {
      const files = this.orderFilesDataSet?.data
      this.orderCatalog = regionOrderCatalog(files?.type === 'file' ? files.result : [], todayLayout(this.tasks, this.priorityOrder, new Date(this.referenceTime)))
    }
    this.tagGroups = this.view === 'memo' ? file?.tagGroups ?? [] : []
    this.tagOptions = this.supportsTagFilter() ? taskTagOptions(this.tasks, this.view === 'memo' ? file?.tagOptions ?? [] : []) : []
    if (new Date(this.referenceTime).toDateString() !== new Date().toDateString()) this.referenceTime = Date.now()
    this.applyTagFilter(reconcileTaskTags({ tags: this.selectedTags, includeUntagged: this.includeUntagged }, this.tagOptions, this.tagGroups),
      this.runningOnly)
    if (this.view === 'planned') {
      const groups = plannedGroups(this.tasks)
      if (!samePlannedGroups(this.planGroups, groups, (task: CoreTask): string => dataSet.taskKey(task.id) ?? task.id)) this.planGroups = groups
    }
    this.logbookTaskGroups = this.view === 'logbook' ? logbookGroups(this.tasks, new Date(this.referenceTime)) : []
  }

  overviewIcon(): Resource {
    switch (this.view) {
      case 'today': return $r('app.media.nav_today')
      case 'planned': return $r('app.media.nav_planned')
      case 'waiting': return $r('app.media.nav_waiting')
      case 'anytime': return $r('app.media.nav_anytime')
      case 'someday': return $r('app.media.nav_someday')
      case 'memo': return $r('app.media.nav_memo')
      case 'logbook': return $r('app.media.nav_logbook')
    }
    return $r('app.media.nav_today')
  }

  @Builder
  taskRow(task: CoreTask) {
    TaskSwipeItem({ dataSet: this.taskDataSet(), taskId: this.taskDataSet().taskKey(task.id), readOnly: !this.pageReady,
      selection: this.supportsBatchActions() ? this.selection : undefined,
      selecting: this.selection.selecting, selectionBusy: this.selection.blocked(),
      selectedIndex: this.selection.selectedKeys.indexOf(this.taskDataSet().taskKey(task.id)),
      busy: this.selection.selecting || this.selection.blocked(), menuIdPrefix: `${this.view}_swipe`,
      singleOperations: taskPageActionPolicy(this.view).singleOperations, referenceTime: this.referenceTime,
      longPressActions: this.longPressActions,
      rightSwipeAction: this.rightSwipeAction(), scrollHost: this.listScroller, scrollHostId: 'overview_task_list' })
  }

  @Builder
  overviewContent() {
    Column() {
      if (this.view === 'planned') {
        RegionProjectFilter({ options: this.planRegionOptions, selectedKey: this.selectedPlanRegion?.key ?? '',
          changed: (region: TaskRegionData | null): void => { this.selectPlanRegion(region) } })
          .enabled(!this.selection.selecting && !this.selection.blocked())
      }
      if (this.loading) {
        NotificationEmptyState({ title: localizedText($r('app.string.text_reading_tasks')), busy: true })
      } else if (this.message) {
        NotificationEmptyState({ title: localizedText($r('app.string.text_job_reading_failed')), detail: this.message, actionLabel: localizedText($r('app.string.text_retry')), action: (): void => {
          const dataSet = this.targetDataSet?.error ? this.targetDataSet : this.rangeDataSet?.error ? this.rangeDataSet : this.priorityDataSet?.error ? this.priorityDataSet : this.taskDataSet()
          dataSet.refresh().catch((error: Error): void => { this.message = error.message })
        } })
      } else if (this.needsConfiguration) {
        NotificationEmptyState({ title: this.view === 'memo' ? localizedText($r('app.string.text_no_memo_record')) : localizedText($r('app.string.text_no_eligible_tasks')),
          actionLabel: localizedText($r('app.string.text_go_to_settings')), action: (): void => {
            PageNavigator.shared.pushPage(this.getUIContext(), { url: 'pages/Settings', params: { section: '文件入口' } })
          } })
      } else {
        if (this.supportsTagFilter()) {
          TaskTagFilter({ tags: this.tagOptions, selectedTags: this.selectedTags, exclusiveGroups: this.tagGroups,
            includeUntagged: this.includeUntagged, enableRuningFilter: this.enableRuningFilter, runningOnly: this.runningOnly,
            changed: (selection: TaskTagSelection, runningOnly: boolean): void => {
              this.applyTagFilter(selection, runningOnly)
            } }).enabled(!this.selection.selecting && !this.selection.blocked())
        }
        if (this.tasks.length === 0) {
          NotificationEmptyState({ title: this.view === 'memo' ? localizedText($r('app.string.text_no_memo_record')) : localizedText($r('app.string.text_no_eligible_tasks')),
            detail: this.view === 'memo' ? localizedText($r('app.string.text_all_title_records_in_the_configuration_file')) : this.view === 'today' ? localizedText($r('app.string.text_there_are_no_expired_or_expired_mandates')) : localizedText($r('app.string.text_you_can_refresh_this_list_by_synchronizing')) })
        } else if (this.visibleTasks.length === 0) {
          NotificationEmptyState({ title: this.runningOnly ? localizedText($r('app.string.text_no_ongoing_tasks_eligible_for_screening')) : localizedText($r('app.string.no_tagged_tasks')),
            detail: this.runningOnly ? localizedText($r('app.string.text_adjusts_the_filter_conditions_or_tap_all')) : localizedText($r('app.string.text_select_another_tab_or_tap_all_to')),
            actionLabel: localizedText($r('app.string.text_show_all')), action: (): void => { this.applyTagFilter({ tags: [], includeUntagged: false }) } })
        } else if (this.view === 'today' || this.view === 'anytime' || this.view === 'waiting') {
          TodayTaskList({ sections: this.sections, timedItems: this.timedItems, referenceTime: this.referenceTime, singleOperations: taskPageActionPolicy(this.view).singleOperations,
            bulkOperations: taskPageActionPolicy(this.view).bulkOperations, selection: this.selection,
            longPressActions: this.longPressActions,
            changed: (): void => { this.applyPageSnapshot() },
            regionKeys: this.view === 'today' ? this.todayRegionKeys : [],
            todayFlag: this.view !== 'today',
            regionPreviewLimit: (this.view === 'anytime' || this.view === 'waiting') ? 3 : 0,
            dataSet: this.taskDataSet(),
            positionKey: this.view, readOnly: !this.pageReady })
        } else if (this.view === 'planned') {
          PlannedTaskList({ dataSet: this.taskDataSet(), readOnly: !this.pageReady, singleOperations: taskPageActionPolicy(this.view).singleOperations,
            bulkOperations: taskPageActionPolicy(this.view).bulkOperations, selection: this.selection,
            longPressActions: this.longPressActions,
            changed: (): void => { this.applyPageSnapshot() }, groups: this.planGroups, referenceTime: this.referenceTime })
        } else if (this.view === 'logbook') {
          LogbookTaskList({ ready: this.pageReady, dataSet: this.taskDataSet(), groups: this.logbookTaskGroups, referenceTime: this.referenceTime,
            longPressActions: this.longPressActions })
        } else {
          List({ scroller: this.listScroller }) {
            if (this.showNotifications) {
              ListItem() { CoreNotificationsView({ horizontalInset: 12 }) }
                .margin({ bottom: this.view === 'memo' ? 12 : 0 })
            }
            ForEach(this.visibleTasks, (task: CoreTask) => {
              if (this.view === 'memo') {
                ListItem() {
                  MemoListItem({ task, busy: this.deletingMemo || !this.pageReady, open: (): void => { PageNavigator.shared.pushPage(this.getUIContext(), { url: 'pages/MemoEdit', params: { task } }) } })
                    .margin({ left: 16, right: 16 })
                }.margin({ bottom: 12 })
                  .swipeAction({ end: this.memoDeleteAction(task), edgeEffect: SwipeEdgeEffect.None })
              } else {
                this.taskRow(task)
              }
            }, (task: CoreTask) => taskRenderKey(task))
            if (this.view === 'memo') {
              ListItem() { Column().height(104) }
            }
          }.id('overview_task_list').width('100%').layoutWeight(1).padding({ bottom: this.view === 'memo' ? 0 : this.selection.selecting ? 196 : 16 })
            .scrollBar(BarState.Off)
            .enableScrollInteraction(!this.checklistDragging)
            .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
            .edgeEffect(EdgeEffect.None)
        }
      }
    }.width('100%').height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      AppShell({ title: overviewTitle(this.view), activeRoute: this.pageRoute, activeOverview: this.view,
        titleIcon: this.overviewIcon(), requiresRepository: true,
        repositoryReadyChanged: (ready: boolean): void => { this.repositoryReady = ready },
        actionLabel: this.view === 'today' ? localizedText($r('app.string.text_more_operations_today')) : '', actionMenuItems: this.todayActions(),
        drawerOpen: $drawerOpen, pullToSync: true, busy: this.deletingMemo || this.orderSaving || this.supportsBatchActions() && this.selection.blocked(),
        pullDisabled: this.orderSheetOpen || this.supportsBatchActions() && this.selection.selecting }) {
        ForEach([this.taskDataSet()], (_dataSet: DataSet) => { this.overviewContent() }, (dataSet: DataSet) => dataSet.identity)
      }
      if (this.repositoryReady && this.view === 'someday' && !this.drawerOpen) {
        TaskSelectionToolbar({ selection: this.selection, operations: taskPageActionPolicy(this.view).bulkOperations, idPrefix: this.view })
      }
      if (this.repositoryReady && this.view === 'memo' && this.pageReady && !this.needsConfiguration && !this.drawerOpen) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ui_add_memo')).width(28).height(28)
        }.id('memo_create').width(56).height(56).backgroundColor(UiColor.primary)
          .shadow({ radius: 12, color: '#33000000', offsetY: 4 }).margin({ bottom: 24 })
          .accessibilityText($r('app.string.note_create'))
          .enabled(!this.deletingMemo)
          .onClick((): void => {
            PageNavigator.shared.pushPage(this.getUIContext(), { url: 'pages/MemoEdit', params: { create: true } })
          })
      }
    }.width('100%').height('100%')
      .bindSheet($$this.orderSheetOpen, this.regionOrderSheet, {
        height: '80%', detents: ['80%', '95%'], preferType: SheetType.BOTTOM,
        backgroundColor: UiColor.container, showClose: false,
        onWillDismiss: (_action): void => { this.orderController.requestClose() }
      })
  }
}
