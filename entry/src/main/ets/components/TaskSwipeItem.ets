import { localizedText } from '../ui/LocalizedText'
import { TaskSelectionController } from '../ui/TaskSelectionController'
import { TaskRecordActionController } from '../ui/TaskRecordActionController'
import { TaskRecordOperations, TaskRecordOperation } from '../services/TaskRecordOperations'
import { KeyboardAvoidMode } from '@kit.ArkUI'
import { OrgFileCreateService } from '../services/OrgFileCreateService'
import { OrgFileRepositoryOption } from '../ui/OrgFileCreatePresentation'
import { TaskInlineSession } from '../services/TaskInlineService'
import { OrgFileCreateSheet } from './editors/OrgFileCreateSheet'
import { DataSet } from '../services/DataSet'
import { CoreTask, CoreTaskOperationGroup, CoreTaskPath, CoreTaskMovement, CoreTaskModificationOperation, CoreBridgeError, coreErrorMessage } from '../services/NativeCoreService'
import { TaskSwipeOperations } from './TaskSwipeOperations'
import { TaskActionItem, TaskOperation, TaskSingleOperation, TaskRightSwipeAction, TaskLongPressAction, taskSingleMenu, taskSwipeMenu, taskActionPolicy, taskSwipeMenuWidth } from '../ui/TaskActionPresentation'
import { TaskStateCategory, taskStateToggleCategory, taskStateToggleWaitCategory } from '../ui/TaskStatePresentation'
import { TaskEditorController } from '../ui/TaskEditorController'
import { InternalLinkProcessor } from '../ui/InternalLinkProcessor'
import { RegionAreaPolicy, TaskDateDisplay, TaskTimeDisplay } from '../ui/TaskListPresentation'
import { TaskSwipeActions } from './TaskSwipeActions'
import { TaskSelectionRow } from './TaskSelectionRow'
import { TaskEditor } from './editors/TaskEditor'
import { RightSwipe, SwipeMenuCoordinator } from './controls/RightSwipe'
import { PopupMenuItem } from './controls/PopupMenu'

// 列表和文档共用双向滑动入口；页面专属菜单与动作通过插槽和回调接入。
@Component
export struct TaskSwipeItem {
  dataSet: DataSet | undefined = undefined
  taskId: string = ''
  @Prop readOnly: boolean = false
  @Prop busy: boolean = false
  @Prop interactionEnabled: boolean = true
  @Prop listItem: boolean = true
  menuCoordinator: SwipeMenuCoordinator | undefined = undefined
  @Prop listOutset: number = 0
  @Prop itemId: string = ''
  selection: TaskSelectionController | undefined = undefined
  @Prop menuIdPrefix: string = 'task_swipe'
  @Prop rightSwipeAction: TaskRightSwipeAction | undefined = undefined
  menuAvailable: (() => boolean) | undefined = undefined
  dateGroupChanged: ((before: CoreTask, after: CoreTask) => boolean) | undefined = undefined
  @BuilderParam menuContent: (activate: (action: TaskOperation) => void) => void = this.swipeMenu
  internalLinkProcessor: InternalLinkProcessor | undefined = undefined
  @Prop contentHidden: boolean = false
  @Prop addContentRequest: number = 0
  @Prop canAddContent: boolean = false
  addContent: () => void = () => {}
  @Prop includeStructureActions: boolean = false
  @Prop shortActionLabels: boolean = false
  @Prop attentionRequested: boolean = false
  attentionStarted: () => void = () => {}
  @Prop canOrderChildren: boolean = false
  structureActions: (canOrder: boolean) => PopupMenuItem[] = () => []
  @Prop hiddenTags: string[] = []
  // 长按浮动工具栏能力；默认空数组不启用，由页面独立配置。
  @Prop longPressActions: TaskLongPressAction[] = []
  @Prop instanceKey: string = ''
  @Prop selecting: boolean = false
  @Prop selectionBusy: boolean = false
  @Prop selectedIndex: number = -1
  @Prop dateDisplay: TaskDateDisplay = TaskDateDisplay.None
  @Prop todayFlag: boolean = true
  @Prop timeDisplay: TaskTimeDisplay = TaskTimeDisplay.None
  @Prop regionAreaPolicy: RegionAreaPolicy | undefined = undefined
  @Prop referenceTime: number = Date.now()
  scrollHost: Scroller | undefined = undefined
  scrollHostId: string = ''
  private controller: TaskEditorController = new TaskEditorController((group: CoreTaskOperationGroup): void => {
    this.receiveOperation(group).catch((error: Error): void => { this.reportOperationError(error) })
  })
  @State projectOpen: boolean = false
  @State projectLoading: boolean = false
  @State projectGenerating: boolean = false
  @State projectTyping: boolean = false
  @State projectMessage: string = ''
  @State projectSource: CoreTask | undefined = undefined
  @State projectRepositories: OrgFileRepositoryOption[] = []
  private projectOwner: string = ''
  private projectScope: string = ''
  private projectKeyboardAvoidMode: KeyboardAvoidMode | undefined = undefined
  private recordActions: TaskRecordActionController = new TaskRecordActionController()
  @State recordActionPending: boolean = false
  @State submitting: boolean = false
  @Prop @Watch('operationsChanged') singleOperations: TaskSingleOperation[] = []
  @State toggleStateCategory: TaskStateCategory | null = null
  @State toggleWaitCategory: TaskStateCategory | null = null
  @StorageLink('taskInlineTyping') inlineTyping: boolean = false
  @StorageLink('taskChecklistDragging') checklistDragging: boolean = false
  @BuilderParam content: (controller: TaskEditorController) => void = this.taskEditor
  private active: boolean = false
  private stopWatching: (() => void) | undefined = undefined

  aboutToAppear(): void {
    this.active = true
    this.operationsChanged()
  }
  aboutToDisappear(): void { this.active = false; this.recordActions.close(); this.closeProject(true); this.stopWatching?.(); this.stopWatching = undefined; this.controller.release() }

  private taskDataSet(): DataSet {
    if (!this.dataSet) throw new Error(localizedText($r('app.string.text_no_page_data_management_objects_provided')))
    return this.dataSet
  }

  operationsChanged(): void {
    this.stopWatching?.(); this.stopWatching = undefined
    this.toggleStateCategory = null
    this.toggleWaitCategory = null
    if (!this.active || (!this.singleOperations.includes(TaskOperation.ToggleState) && !this.singleOperations.includes(TaskOperation.ToggleWait))) return
    this.stopWatching = this.taskDataSet().watchTask(this.taskId, (change): void => {
      if (!this.active) return
      if (this.singleOperations.includes(TaskOperation.ToggleState)) this.toggleStateCategory = taskStateToggleCategory(change.task)
      if (this.singleOperations.includes(TaskOperation.ToggleWait)) this.toggleWaitCategory = taskStateToggleWaitCategory(change.task)
    })
  }

  hostBlocked(): boolean {
    return !this.active || !this.interactionEnabled || this.readOnly || this.busy ||
      this.inlineTyping || this.checklistDragging
  }

  gesturesBlocked(): boolean { return this.hostBlocked() || this.recordActionPending || this.projectLoading || this.projectOpen }

  blocked(): boolean {
    return this.gesturesBlocked() || !!this.controller?.isBound() && !this.controller.canActivate()
  }

  rightSwipeAvailable(): boolean {
    return !this.blocked() && this.rightSwipeAction !== undefined && this.controller.canActivate()
  }

  leftSwipeAvailable(): boolean {
    // 原生菜单只依赖宿主响应式状态；编辑器在子控件更新期间的瞬时状态由按钮执行时校验。
    return !this.gesturesBlocked() && (this.menuAvailable ? this.menuAvailable() : this.swipeMenuItems().length > 0)
  }

  operationEnabled(action: TaskOperation): boolean {
    return action === TaskOperation.Select ? this.selection !== undefined :
      this.singleOperations.some(operation => operation === action) || this.rightSwipeAction === action
  }

  async activateOperation(action: TaskOperation): Promise<void> {
    const allowed = (): boolean => !this.hostBlocked() && this.operationEnabled(action)
    if (this.recordActionPending || this.projectOpen || this.projectLoading || !allowed()) return
    let group: CoreTaskOperationGroup | undefined = undefined
    try {
      switch (action) {
        case TaskOperation.Select: await this.selection?.start(this.taskId); return
        case TaskOperation.Reopen: case TaskOperation.Restore: case TaskOperation.Clear:
          await this.executeRecordAction(action, allowed); return
        case TaskOperation.Project: await this.openProject(allowed); return
        case TaskOperation.ToggleState:
          if (this.toggleStateCategory === TaskStateCategory.Doing) group = await this.controller.start(allowed)
          else if (this.toggleStateCategory === TaskStateCategory.Todo) group = await this.controller.stop(allowed)
          break
        case TaskOperation.ToggleWait:
          group = await this.controller.toggleWait(allowed)
          break
        case TaskOperation.Wait: group = await this.controller.wait(allowed); break
        case TaskOperation.Cancel: group = await this.controller.cancelTask(allowed); break
        case TaskOperation.Delete: group = await this.controller.startDelete(allowed); break
        case TaskOperation.Move: group = await this.controller.startMove(allowed); break
        case TaskOperation.Schedule: group = await this.controller.startSchedule(allowed); break
        case TaskOperation.Deadline: group = await this.controller.startDeadline(allowed); break
        case TaskOperation.Someday: group = await this.controller.moveToSomeday(allowed); break
        case TaskOperation.Memo: group = await this.controller.convertToMemo(allowed); break
      }
      if (group && action === TaskOperation.Move) {
        const operation = group.operations[0]
        if (operation?.type === 'Movement') {
          await this.submitOperationGroups([group], allowed, false, (operation.data as CoreTaskMovement).position.parent)
        }
      } else if (group) await this.receiveOperation(group, allowed)
    } catch (error) { this.reportOperationError(error as Error) }
  }

  private async executeRecordAction(action: TaskRecordOperation, allowed: () => boolean): Promise<void> {
    this.recordActionPending = true
    const dataSet = this.taskDataSet(), scope = dataSet.identity
    const valid = (): boolean => allowed() && scope === dataSet.identity
    try {
      if (!await TaskInlineSession.end(false)) return
      if (!valid()) return
      if (dataSet.error) throw new Error(dataSet.error)
      const source = dataSet.getTask(this.taskId)
      if (!source) throw new Error(localizedText($r('app.string.text_job_removed_please_refresh_and_try_again')))
      const result = await this.recordActions.execute(this.getUIContext(), dataSet, [source], action, valid)
      if (valid() && result.retainedKeys.length) {
        try { this.getUIContext().getPromptAction().showToast({ message: TaskRecordOperations.retainedMessage(result.retainedKeys.length), duration: 3000 }) }
        catch (_) { /* 页面退出时提示可能不可用。 */ }
      }
    } finally { this.recordActionPending = false }
  }

  private async openProject(allowed: () => boolean): Promise<void> {
    const dataSet = this.taskDataSet()
    this.projectLoading = true
    this.projectScope = dataSet.identity
    const valid = (): boolean => allowed() && this.dataSet === dataSet && dataSet.identity === this.projectScope
    try {
      if (this.listItem && this.scrollHost) {
        try { (this.scrollHost as ListScroller).closeAllSwipeActions() } catch (_) { /* 尚未绑定的列表无需收回菜单。 */ }
      }
      await new Promise<void>(resolve => setTimeout(resolve, 260))
      if (!valid() || !await TaskInlineSession.end(true)) return
      await dataSet.settle()
      if (!valid()) return
      if (dataSet.error) throw new Error(dataSet.error)
      const source = dataSet.getTask(this.taskId)
      if (!source) return
      this.projectOwner = `project:${this.getUniqueId()}`
      if (!await TaskInlineSession.begin(this.projectOwner, async (): Promise<boolean> => {
        this.dismissProject()
        return false
      })) return
      const repositories = await OrgFileCreateService.repositories(this.getUIContext().getHostContext()!)
      if (!valid()) return
      this.projectRepositories = repositories
      this.projectSource = source
      this.projectMessage = ''
      this.projectKeyboardAvoidMode = this.getUIContext().getKeyboardAvoidMode()
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
      this.projectOpen = true
    } finally {
      this.projectLoading = false
      if (!this.projectOpen) this.closeProject()
    }
  }

  private dismissProject(): void {
    if (this.projectLoading || this.projectGenerating || this.submitting) return
    if (this.projectTyping) {
      this.getUIContext().getFocusController().clearFocus()
      this.projectTyping = false
      return
    }
    this.closeProject()
  }

  private closeProject(force: boolean = false): void {
    if (!force && (this.projectLoading || this.projectGenerating || this.submitting)) return
    if (this.projectKeyboardAvoidMode !== undefined) {
      this.getUIContext().setKeyboardAvoidMode(this.projectKeyboardAvoidMode)
      this.projectKeyboardAvoidMode = undefined
    }
    this.projectOpen = false
    this.projectTyping = false
    this.projectSource = undefined
    this.projectRepositories = []
    this.projectMessage = ''
    TaskInlineSession.release(this.projectOwner)
    this.projectOwner = ''
  }

  private async submitProject(group: CoreTaskOperationGroup): Promise<void> {
    if (!this.projectOpen || this.submitting) return
    this.projectMessage = ''
    try {
      const allowed = (): boolean => this.active && this.projectOpen && !this.hostBlocked() &&
        this.operationEnabled(TaskOperation.Project) && this.taskDataSet().identity === this.projectScope
      await this.submitOperationGroups([group], allowed, true)
      if (this.active) this.closeProject(true)
    } catch (error) { if (this.active) this.projectMessage = coreErrorMessage(error as CoreBridgeError) }
  }

  private reportOperationError(error: Error): void {
    if (!this.active) return
    try { this.getUIContext().getPromptAction().showToast({ message: coreErrorMessage(error as CoreBridgeError), duration: 3000 }) }
    catch (_) { /* 页面退出后提示可能不可用。 */ }
  }

  async receiveOperation(group: CoreTaskOperationGroup, allowed: () => boolean = () => true): Promise<void> {
    if (this.hostBlocked() || !allowed()) return
    const regroupOnConfirm = this.dateGroupChanged !== undefined && TaskInlineSession.owns(this.taskId) &&
      group.operations.some(operation => operation.type === 'Modification' &&
        (operation.data as CoreTaskModificationOperation).modifications.some(change => change.field === 'SCHEDULE' || change.field === 'DEADLINE'))
    const before = regroupOnConfirm ? this.taskDataSet().getTask(this.taskId) : undefined
    await this.submitOperationGroups([group], allowed, before !== undefined)
    // 日期确认后结束当前行的编辑会话，让计划列表一次应用新分组。
    if (!before || this.hostBlocked() || !TaskInlineSession.owns(this.taskId) || !this.controller.canActivate()) return
    const after = this.taskDataSet().getTask(this.taskId)
    if (after && this.dateGroupChanged?.(before, after)) await TaskInlineSession.end(true)
  }

  async submitOperationGroups(groups: CoreTaskOperationGroup[], allowed: () => boolean = () => true,
    waitForCompletion: boolean = false, moveDestination?: CoreTaskPath): Promise<void> {
    const canSubmit = (): boolean => !this.hostBlocked() && allowed()
    if (!canSubmit()) throw new Error(localizedText($r('app.string.text_operation_cancelled')))
    this.submitting = true
    try { await TaskSwipeOperations.submit(this.taskDataSet(), groups, canSubmit, waitForCompletion, moveDestination) }
    finally { this.submitting = false }
  }

  swipeMenuItems(close?: () => void): TaskActionItem[] {
    const activate = (action: TaskOperation): void => { close?.(); this.activateOperation(action) }
    if (this.includeStructureActions) {
      const items = taskSingleMenu(this.singleOperations, activate, this.toggleStateCategory, this.toggleWaitCategory)
      const refactor = this.structureActions(this.canOrderChildren).find(item => item.title === localizedText($r('app.string.text_reconstruct')))
      if (refactor) items.unshift({ id: TaskOperation.Refactor, title: refactor.title, label: localizedText($r('app.string.text_reconstruct_task')), icon: refactor.icon!,
        action: (): void => { close?.(); refactor.action() } })
      if (this.canAddContent) items.unshift({ id: 'addContent', title: localizedText($r('app.string.text_add')), label: localizedText($r('app.string.text_add_task_2')), icon: $r('app.media.ui_add'),
        action: (): void => { close?.(); if (!this.blocked()) this.addContent() } })
      return items
    }
    return this.selection ? taskSwipeMenu(taskActionPolicy({ singleOperations: this.singleOperations }), activate, this.toggleStateCategory, this.toggleWaitCategory) :
      taskSingleMenu(this.singleOperations, activate, this.toggleStateCategory, this.toggleWaitCategory)
  }

  @Builder
  swipeMenu(_activate: (action: TaskOperation) => void) {
    TaskSwipeActions({ busy: this.gesturesBlocked(), idPrefix: this.menuIdPrefix,
      items: this.swipeMenuItems() })
  }

  @Builder
  documentSwipeMenu(close: () => void) {
    TaskSwipeActions({ busy: this.gesturesBlocked() || this.submitting, idPrefix: this.menuIdPrefix,
      items: this.swipeMenuItems(close) })
  }

  @Builder
  projectPanel() {
    OrgFileCreateSheet({ source: this.projectSource, converting: true, titleHidden: true, repositories: this.projectRepositories,
      initialRepoId: this.projectSource?.repoId || '', initialRegion: this.projectSource?.category || '',
      initialName: this.projectSource?.heading || '', busy: this.submitting, generating: $projectGenerating,
      message: this.projectMessage, typingChanged: (typing: boolean): void => { this.projectTyping = typing },
      cancel: (): void => { this.closeProject() },
      generated: (group: CoreTaskOperationGroup): void => { this.submitProject(group) } })
  }

  @Builder
  editorContent(controller: TaskEditorController) {
    TaskEditor({ dataSet: this.dataSet, taskId: this.taskId, controller,
      internalLinkProcessor: this.internalLinkProcessor,
      contentHidden: this.contentHidden, hiddenTags: this.hiddenTags, longPressActions: this.longPressActions, instanceKey: this.instanceKey,
      documentContent: this.includeStructureActions, addContentRequest: this.addContentRequest,
      structureActions: this.structureActions, canOrderChildren: this.canOrderChildren,
      includeStructureActions: this.includeStructureActions, shortActionLabels: this.shortActionLabels,
      readOnly: this.readOnly, attentionRequested: this.attentionRequested, attentionStarted: this.attentionStarted,
      dateDisplay: this.dateDisplay, todayFlag: this.todayFlag, timeDisplay: this.timeDisplay, regionAreaPolicy: this.regionAreaPolicy,
      referenceTime: this.referenceTime, scrollHost: this.scrollHost, scrollHostId: this.scrollHostId })
  }

  @Builder
  taskEditor(controller: TaskEditorController) {
    if (this.selection) {
      TaskSelectionRow({ selecting: this.selecting, busy: this.selectionBusy,
        selectedIndex: this.selectedIndex,
        heading: this.dataSet?.getTask(this.taskId)?.heading ?? '',
        begin: (): void => { this.selection?.start(this.taskId) },
        toggle: (): void => { this.selection?.toggle(this.taskId) } }) {
        this.editorContent(controller)
      }
    } else {
      this.editorContent(controller)
    }
  }

  @Builder
  swipeContent() {
    Column() {
      RightSwipe({ disabled: !this.interactionEnabled || this.readOnly || this.busy || this.rightSwipeAction === undefined,
        content: (): void => { this.content(this.controller) }, menuCoordinator: this.menuCoordinator,
        endMenu: (close: () => void): void => { this.documentSwipeMenu(close) },
        menuWidth: this.menuCoordinator && !this.gesturesBlocked() && !this.submitting ? taskSwipeMenuWidth(this.swipeMenuItems()) : 0,
        canOpenMenu: (): boolean => !this.submitting && !this.blocked(),
        canActivate: (): boolean => (this.listItem || !this.submitting) && this.rightSwipeAvailable(), action: (): void => {
          if (this.rightSwipeAction !== undefined) this.activateOperation(this.rightSwipeAction)
        } })
    }.width('100%').bindSheet($$this.projectOpen, this.projectPanel, {
      height: SheetSize.FIT_CONTENT, preferType: SheetType.BOTTOM,
      backgroundColor: '#363A38', showClose: false,
      onWillDismiss: (_action): void => { this.dismissProject() },
      onDisappear: (): void => { this.closeProject() }
    })
  }

  build() {
    if (this.listItem) {
      ListItem() { this.swipeContent() }
      .enabled(this.interactionEnabled)
      .id(this.itemId || this.taskId)
      .width(this.listOutset > 0 ? `calc(100% + ${this.listOutset * 2}vp)` : '100%')
      .margin({ left: -this.listOutset, right: -this.listOutset })
      .swipeAction(!this.leftSwipeAvailable() ? {} : {
        end: { builder: (): void => { this.menuContent((action: TaskOperation): void => { this.activateOperation(action) }) } }, edgeEffect: SwipeEdgeEffect.None })
      .onGestureRecognizerJudgeBegin((_event: BaseGestureEvent, current: GestureRecognizer, others: GestureRecognizer[]): GestureJudgeResult => {
        if (current.isBuiltIn() && current.getType() === GestureControl.GestureType.PAN_GESTURE &&
          others.some((recognizer: GestureRecognizer): boolean =>
            recognizer.getEventTargetInfo().getId() === `${this.menuIdPrefix}_horizontal_menu`)) {
          return GestureJudgeResult.REJECT
        }
        return GestureJudgeResult.CONTINUE
      })
      .shouldBuiltInRecognizerParallelWith((_current: GestureRecognizer, others: GestureRecognizer[]): GestureRecognizer => {
        for (const recognizer of others) {
          if (recognizer.getTag() === 'shared_right_swipe') return recognizer
        }
        return _current
      })
    } else {
      this.swipeContent()
    }
  }
}
