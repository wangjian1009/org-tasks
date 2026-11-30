export interface QueryOrderPart { readonly value: number | string | null; readonly descending: boolean; readonly missingLast: boolean; }
export interface TitleCount {
  readonly completed: number | null;
  readonly total: number | null;
}

export interface TitlePart {
  readonly text: string;
  readonly href: string | null;
  readonly isLink: boolean;
  readonly count: TitleCount | null;
  readonly link: TextLink | null;
  readonly styles?: ContentInlineStyle[];
}

export interface TextLink { readonly start: number; readonly end: number; readonly source: string; readonly title: string; readonly url: string; }
export interface LinkValue { title: string; url: string; }
export interface TaskLinkChange { field: 'title' | 'notes'; link: TextLink; value: LinkValue | null; }

export interface AddressLink {
  readonly uri: string;
  readonly label: string;
}
export interface AppLink {
  readonly uri: string;
  readonly label: string;
}

export interface CoreError extends Error {
  readonly code: 'invalidInput' | 'invalidState' | 'store' | 'bridge' | 'previewUnavailable' | 'previewExpired' | 'previewVersionMismatch' | 'sourceVersionMismatch' | 'conflictTargetRequired' | 'invalidConflictTarget' | 'conflictDecisionRequired' | 'mixedPreviewOperation';
}

export interface TaskPath { repoId: string; file: string | null; titles: string[]; occurrence?: number; }
export interface TaskPosition { parent: TaskPath; after?: TaskPath | null; }
export interface TaskCreationProperty { name: string; value: string; append: boolean; }
export interface TaskCreation {
  position: TaskPosition; title: string; body?: string; state?: string | null; priority?: string | null;
  tags?: string[]; scheduled?: string | null; deadline?: string | null;
  properties?: TaskCreationProperty[]; closed?: string | null;
}
export interface TaskFileInitialTask {
  title: string; body?: string; state?: string | null; priority?: string | null;
  tags?: string[]; scheduled?: string | null; deadline?: string | null;
}
export interface TaskFileNew {
  path: TaskPath; templatePath?: string; templateContent?: string;
  arguments?: Record<string, string>; initTasks?: TaskFileInitialTask[];
}
export interface TaskAddressChange { oldUri: string; newUri: string; }
export type TaskModificationField = 'SET_REMINDER' | 'PROPERTY' | 'TITLE' | 'BODY' | 'NOTES' | 'CHECKLIST' | 'CONTENT_BLOCK' | 'LINK' | 'TODO' | 'PRIORITY' | 'TAGS' | 'SCHEDULE' | 'SCHEDULE_REPEAT' | 'DEADLINE' | 'DEADLINE_REPEAT' | 'ADDRESS_LINK';
export type TaskRepeatMode = 'cumulative' | 'catchUp' | 'afterCompletion';
export type TaskRepeatUnit = 'hour' | 'day' | 'week' | 'month' | 'year';
export interface TaskRepeatRule { mode: TaskRepeatMode; interval: number; unit: TaskRepeatUnit; }
export interface TaskPlanningTime { start: string; end: string | null; }
export interface TaskPlanningEdit { date: string; time?: TaskPlanningTime | null; }
export interface TaskPlanningInfo { readonly date: string; readonly time: TaskPlanningTime | null; }
export interface TaskRepeatInfo { readonly date: string; readonly hasTime: boolean; readonly rule: TaskRepeatRule | null; }
export interface TaskChecklistItem { readonly id: string; readonly siblingGroup: string; readonly text: string; readonly checked: boolean; readonly partial: boolean; readonly depth: number; }
export interface TaskEditContent { readonly noteRequiredStates: string[]; readonly ownTags: string[]; readonly notes: string; readonly notesHtml: string; readonly checklist: TaskChecklistItem[]; readonly blocks: ContentBlock[]; readonly contentTree?: ContentNode[]; readonly scheduledRepeat: TaskRepeatInfo | null; readonly deadlineRepeat: TaskRepeatInfo | null; readonly scheduledPlanning: TaskPlanningInfo | null; readonly deadlinePlanning: TaskPlanningInfo | null; }
export interface SupportTags { readonly tags: string[]; readonly groups: string[][]; }
export type TaskChecklistChange =
  { type: 'add'; text: string } |
  { type: 'insertAfter'; id: string; text: string } |
  { type: 'edit'; id: string; text: string } |
  { type: 'setChecked'; id: string; checked: boolean } |
  { type: 'remove'; id: string } |
  { type: 'move'; id: string; beforeId: string | null };
export interface ContentBlock { readonly id: string; readonly kind: 'text' | 'list' | 'table' | 'checklist'; readonly paragraph: boolean; readonly blankLinesBefore: number; readonly source: string; readonly html: string; readonly items: TaskChecklistItem[]; }
export type ContentInlineStyle = 'bold' | 'italic' | 'underline' | 'strike' | 'code' | 'subscript' | 'superscript';
export interface ContentInline {
  readonly text: string; readonly href: string | null; readonly isLink: boolean;
  readonly link: TextLink | null; readonly styles?: ContentInlineStyle[];
}
export interface ContentNode {
  readonly id: string; readonly kind: 'paragraph' | 'list' | 'item' | 'table' | 'row' | 'rule' | 'cell' | 'quote' | 'literal';
  readonly source: string; readonly blankLinesBefore: number; readonly children?: ContentNode[];
  readonly parts?: ContentInline[]; readonly marker?: string; readonly checkbox?: 'unchecked' | 'checked' | 'partial';
}
export type ContentBlockChange = { type: 'replace' | 'replaceText'; id: string; source: string } | { type: 'link' | 'treeLink'; id: string; link: TextLink; value: LinkValue | null } |
  { type: 'move'; id: string; beforeId: string | null } |
  { type: 'insertLink'; id: string; start: number; end: number; source: string; value: LinkValue } |
  { type: 'insertParagraph'; id: string; source: string } | { type: 'insertLinkedParagraph'; id: string; value: LinkValue };
export interface TaskPropertyChange { name: string; value: string | null; }
export interface TaskModification { field: TaskModificationField; value: number | string | string[] | TaskAddressChange | TaskPropertyChange | TaskChecklistChange | ContentBlockChange | TaskLinkChange | TaskRepeatRule | TaskPlanningEdit | null; }
export interface TaskModificationOperation { path: TaskPath; modifications: TaskModification[]; note?: string; }
export interface TaskMovement { path: TaskPath; position: TaskPosition; }
export interface TaskNoteAddition { path: TaskPath; note: string; }
export interface TaskDeletion { path: TaskPath; }
export interface TaskTrash { path: TaskPath; target: OrgFileRef; }
export interface TaskRestore { path: TaskPath; }
export interface TaskMergeRequest { paths: TaskPath[]; fileVersion: string; }
export interface TaskMergePlan { operationGroup: TaskOperationGroup; mainPath: TaskPath; }
export type TaskStructureEdit =
  | { type: 'add'; id: string; parent: string | null; title: string; task: boolean }
  | { type: 'rename'; id: string; title: string }
  | { type: 'move'; ids: string[]; parent: string | null; after: string | null };
export interface TaskStructureRequest { file: TaskPath; fileVersion: string; edits: TaskStructureEdit[]; }
export interface TaskConfilictSelection { path?: TaskPath; id: string; action: 'discard' | 'useLocal'; target?: ConflictTarget | null; }
export interface TaskFileDeletion { path: TaskPath; }
export interface TaskFileRename { path: TaskPath; newName: string; }
export type TaskOperationType = 'FileNew' | 'FileDeletion' | 'FileRename' | 'FileHaderModification' | 'Creation' | 'Modification' | 'Note' | 'Movement' | 'Deletion' | 'Trash' | 'Restore' | 'ConfilictSelection';
export interface TaskOperation { type: TaskOperationType; data: TaskFileNew | TaskFileDeletion | TaskFileRename | FileHaderModification | TaskCreation | TaskModificationOperation | TaskNoteAddition | TaskMovement | TaskDeletion | TaskTrash | TaskRestore | TaskConfilictSelection; }
export interface TaskFileVersion { repoId: string; file: string; version: string; }
export interface TaskOperationGroup { operationId?: string | null; operations: TaskOperation[]; fileVersions?: TaskFileVersion[]; }
// 事件中的记录是纯数据，不具有 native Task/OrgFileMetadata 对象的方法。
export interface DataFileRecord {
  repoId: string; path: string; title: string | null; titleParts: TitlePart[];
  projectName: string | null; category: string | null; tagOptions: string[];
  priorityOptions: TaskPriority[]; defaultPriority: TaskPriority; tagGroups: string[][]; tagRows: string[][];
  hasConflict: boolean; isIgnore: boolean; taskStateCounts: TaskStateCount[];
  byteLength: number; modifiedAt: number | null; fileVersion: string; headerEntries: FileHeaderEntry[];
}
export interface DataDateRecord { date: string; active: boolean; }
export interface DataTaskRecord {
  id: string; fullPath: TaskPath; fileMetadata: DataFileRecord; fileVersion: string;
  editContent: TaskEditContent; supportTags: SupportTags | null; category: string | null;
  line: number; column: number; byteOffset: number; level: number;
  state: TaskState | null; stateType: 'Todo' | 'Done' | 'None'; priority: TaskPriority | null;
  ownTags: string[]; inheritedTags: string[]; title: string; body: string; addressLinks: AddressLink[]; appLinks: AppLink[];
  isRepeating: boolean; isHabit: boolean; reminderAt: number | null; properties: Record<string, string>; hasAttach: boolean;
  scheduled: DataDateRecord | null; deadline: DataDateRecord | null;
  scheduledWarning: string | null; deadlineWarning: string | null;
  closed: DataDateRecord | null; closedAt: number | null;
  created: DataDateRecord | null; createdAt: number | null; modifiedAt: number | null; deletedAt: number | null;
  events: DataDateRecord[];
}
export interface TaskDataSnapshot { task: DataTaskRecord; position: TaskPosition; view?: Task; }
export interface TaskDataChange {
  kind: 'created' | 'updated' | 'deleted' | 'moved';
  before: TaskDataSnapshot | null; after: TaskDataSnapshot | null;
}
export interface FileDataChange {
  before: DataFileRecord | null; after: DataFileRecord;
  beforeVersion: string | null; afterVersion: string;
  beforeView?: OrgFileMetadata; afterView?: OrgFileMetadata;
}
export type DataChangeEvent = {
  type: 'notificationEvent'; repoId: string; operationId: string | null;
  files: FileDataChange[] | null; changes: TaskDataChange[];
  removedFiles?: OrgFileRef[]; categories?: TaskCategory[]; notifications: CoreNotification[];
};
export interface ExternalFileChange { file: OrgFileRef; kind: 'created' | 'deleted' | 'updated'; }
export interface ExternalFileChanged { type: 'externalFileChanged'; changeFiles: ExternalFileChange[]; }
export type ExternalFileMonitor = (event: ExternalFileChanged) => void;
export type QuerySubscriptionStatus = 'current' | 'awaitingEvents' | 'invalidated' | 'closed';
export interface QuerySubscriptionRequest { query: CoreQuery; callback: DataChangeMonitor; operationId?: string | null; repositoryBindings?: QueryRepositoryBinding[]; }
export interface QuerySubscriptionStart { subscriptionId: number; data: CoreQueryResult; operationId: string | null; }
export type DataChangeMonitor = (event: DataChangeEvent) => void;
export interface RefileTargetQuery { files?: OrgFileRef[]; excludedFiles?: OrgFileRef[]; includeProjectRoots?: boolean; fileRoots?: OrgFileRef[]; }
export interface RefileTarget {
  repoId: string; path: string; fullPath: TaskPath; headingPath: string[]; position: SourcePosition;
  category: string | null; projectName: string | null; fileVersion: string; titleParts: TitlePart[];
}
export interface DocumentLinkTarget { target: string; priority: number; }
export interface DocumentSection { path: TaskPath | null; html: string; blocks: ContentBlock[]; contentTree?: ContentNode[]; linkTargets: DocumentLinkTarget[]; }
export type FileHeaderValueKind = 'text' | 'category' | 'fileTags' | 'tagConfig';
export interface FileHeaderEditSpec { kind: FileHeaderValueKind; protectedTags: string[]; }
export interface FileHeaderEntry { id: string; name: string; value: string; keyword: boolean; tags: string[]; edit: FileHeaderEditSpec | null; }
export type FileHeaderValue = { type: 'text'; value: string } | { type: 'tags'; value: string[] };
export interface FileHeaderValueChange { entryId: string; value: FileHeaderValue; }
export interface FileHaderModification { file: OrgFileRef; changes: FileHeaderValueChange[]; }
export class OrgFile {
  private constructor();
  readonly repoId: string;
  readonly path: string;
  readonly fullPath: TaskPath;
  readonly todo: TodoMetadata;
  readonly fileVersion: string;
  category(): string | null;
  title(): string | null;
  titleParts(): TitlePart[];
  sourceBytes(): Uint8Array;
  renderHtml(): string;
  renderDocumentHtml(): string;
  documentSections(): DocumentSection[];
  fileTags(): string[];
  headerEntries(): FileHeaderEntry[];
  specialTags(): string[];
  project(): string | null;
  conflicts(): FileConflict[];
  nodes(): Task[];
  node(path: TaskPath): Task;
  editableNodePaths(): TaskPath[];
  insertionPositions(): TaskPosition[];
  readonly hasConflict: boolean;
  readonly conflictIds: string[];
}

export interface TaskLogEntry { timestamp: string; noteHtml: string; }
export interface TaskStateChange extends TaskLogEntry { type: 'taskStateChange'; from: string; to: string; }
export interface TaskNote extends TaskLogEntry { type: 'taskNote'; }
export interface TaskClosingNote extends TaskLogEntry { type: 'taskClosingNote'; }
export interface TaskPlanningLog extends TaskLogEntry {
  type: 'taskReschedule' | 'taskScheduleRemoval' | 'taskDeadlineChange' | 'taskDeadlineRemoval';
  previous: string;
}
export interface TaskRefile extends TaskLogEntry { type: 'taskRefile'; }
export interface TaskClock { type: 'taskClock'; start: string; end: string | null; duration: string | null; }
export interface TaskLogOther { type: 'other'; html: string; }
export type TaskLog = TaskStateChange | TaskNote | TaskClosingNote | TaskPlanningLog | TaskRefile | TaskClock | TaskLogOther;

export class Task {
  readonly orderKey?: QueryOrderPart[];
  private constructor();
  isDone(): boolean;
  property(name: string): string | null;
  project(): string | null;
  readonly projectName: string | null;
  // Core 生成的明文逻辑路径，独立于源字节偏移、状态和首尾进度。
  readonly id: string;
  readonly fullPath: TaskPath;
  readonly taskId: string | null;
  readonly fileVersion: string;
  readonly repoId: string;
  readonly heading: string;
  readonly category: string | null;
  readonly headingParts: TitlePart[];
  readonly state: TaskState | null;
  taskStateOf(category: TaskStateCategory): TaskState | null;
  readonly createdAt: number | null;
  readonly closedAt: number | null;
  readonly modifiedAt: number | null;
  readonly deletedAt: number | null;
  readonly priority: TaskPriority | null;
  readonly priorityOptions: TaskPriority[];
  readonly defaultPriority: TaskPriority;
  taskPriorityOf(category: PeriodCategory): TaskPriority | null;
  readonly scheduled: string;
  readonly deadline: string;
  readonly tags: string[];
  readonly ownTags: string[];
  readonly inheritedTags: string[];
  readonly supportTags: SupportTags | null;
  readonly editContent: TaskEditContent;
  readonly filePath: string;
  readonly fileName: string;
  readonly level: number;
  readonly body: string;
  readonly bodyFirstLine: string | null;
  readonly addressLinks: AddressLink[];
  readonly appLinks?: AppLink[];
  readonly bodyHtml: string;
  readonly logbookHtml: string;
  readonly logs: TaskLog[];
  readonly progress: number;
  readonly hasList: boolean;
  readonly hasText: boolean;
  readonly isRepeating: boolean;
  readonly isHabit: boolean;
  readonly reminderAt: number | null;
  readonly properties: Readonly<Record<string, string>>;
  readonly hasAttach: boolean;
}

export interface SyncRecord {
  id: string;
  triggerReason: string | null;
  result: 'succeeded' | 'failed' | 'cancelled' | 'interrupted' | null;
  started_at: number | null;
  finished_at: number | null;
  files: number | null;
  downloadedFiles: number | null;
  uploadedFiles: number | null;
  conflicts: string[];
  conflictCount: number | null;
  incomplete: boolean;
  issues: string[];
  executionResult: 'succeeded' | 'failed' | 'cancelled' | 'interrupted' | null;
  transfer: 'unchanged' | 'download' | 'upload' | 'bidirectional' | null;
  errorCategory: 'Network' | 'Authentication' | 'Tls' | 'Validation' | 'LocalStorage' | 'Conflict' | null;
  errorMessage: string | null;
}

export interface SyncFileRecord {
  path: string | null;
  outcome: 'unchanged' | 'downloaded' | 'uploaded' | 'created' | 'deleted' | 'updated' | 'merged' | 'conflict' | 'failed' | 'skipped' | null;
  section: 'upload' | 'download' | 'merge' | 'unchanged' | 'conflict' | null;
  backup: OrgFileMetadata | null;
}

export interface SyncHistoryError { path: string | null; message: string; }

export interface SyncRecordDetail {
  summary: SyncRecord;
  files: SyncFileRecord[];
  errors: SyncHistoryError[];
}

export type WebDavSyncEvent =
  | { type: 'started'; repoId: string }
  | { type: 'listingStarted' }
  | { type: 'listed'; files: number }
  | { type: 'fileStarted'; path: string; index: number; total: number }
  | { type: 'fileProcessed'; path: string; action: string; state: string }
  | { type: 'httpRequest'; method: string; path: string }
  | { type: 'httpResponse'; method: string; path: string; status: number | null }
  | { type: 'finished'; result: 'succeeded' | 'failed' | 'cancelled' | 'interrupted'; files: number };

export type WebDavSyncMonitor = (event: WebDavSyncEvent) => void;

export type SyncTriggerReason = 'remoteChanged' | 'localChanged' | 'manual' | 'repositoryCreated' | 'repositoryReset';
export interface SyncOptions { excludedDirectories: string[]; triggerReason?: SyncTriggerReason; }

export interface QueryRepositoryBinding { id: string; rootDirectory: string; }

export interface OrgFileRef { repoId: string; path: string; }

export interface TaskQuery {
  expression?: string;
  categories?: (string | null)[];
  includeFiles?: OrgFileRef[];
  excludeFiles?: OrgFileRef[];
  fullFiles?: OrgFileRef[];
  includeIgnored?: boolean;
}

export interface TaskCategory {
  key: string;
  category: string | null;
  count: number;
}

export interface TaskQueryResult {
  tasks: Task[];
  categories: TaskCategory[];
  fullFiles: OrgFile[];
}

export interface FileQuery {
  includeFiles?: OrgFileRef[];
  excludeFiles?: OrgFileRef[];
  fileTags?: string[];
  isProject?: boolean | null;
  includeIgnored?: boolean;
}
export interface TaskCoreQuery { type: 'task'; query: TaskQuery; repoIds?: string[]; }
export interface FileCoreQuery { type: 'file'; query: FileQuery; }
export type CoreQuery = TaskCoreQuery | FileCoreQuery;
export interface TaskCoreQueryResult { type: 'task'; result: TaskQueryResult; }
export interface FileCoreQueryResult { type: 'file'; result: OrgFileMetadata[]; }
export type CoreQueryResult = TaskCoreQueryResult | FileCoreQueryResult;

export class WebDavSyncPolicy {
  constructor(webdavUrl: string, username: string, password: string);
  testConnection(): Promise<void>;
}

export interface SyncConflictNotification {
  type: 'syncConflict';
  rootDirectory: string;
  repoId: string;
  path: string;
}

export interface SyncRequiredNotification { type: 'syncRequired'; }
export interface SyncBaselineUnavailableNotification {
  type: 'syncBaselineUnavailable'; repoId: string; rootDirectory: string;
  reason: 'missing' | 'invalid' | 'inconsistent' | 'io';
}
export interface RepositoryRootMissingNotification { type: 'repositoryRootMissing'; rootDirectory: string; }
export type CoreNotification = SyncConflictNotification | SyncRequiredNotification | SyncBaselineUnavailableNotification | RepositoryRootMissingNotification;
export interface NotificationScope { repositoryErrorRoots: string[]; syncRoots: string[]; }
export interface RepositoryRootStatus { rootDirectory: string; repoId: string | null; }
export interface NotificationSnapshot { type: 'snapshot'; revision: number; notifications: CoreNotification[]; }
export type NotificationChange =
  { kind: 'added'; notification: CoreNotification } |
  { kind: 'removed'; notification: CoreNotification } |
  { kind: 'updated'; before: CoreNotification; after: CoreNotification };
export interface NotificationDelta { type: 'changed'; fromRevision: number; revision: number; changes: NotificationChange[]; }
export type NotificationUpdate = NotificationSnapshot | NotificationDelta;
export type NotificationUpdateMonitor = (event: NotificationUpdate) => void;

export type RemoteChangeState = 'unchanged' | 'changed' | 'unknown';
export interface RepoRemoteChange { repoId: string; state: RemoteChangeState | null; error: CoreError | null; }
export interface RepoSyncResult { repoId: string; record: SyncRecord | null; error: CoreError | null; }
export interface BackupPackResult { fileCount: number; totalBytes: number; }
export class Workspace {
  setSyncPolicy(repoId: string, policy: WebDavSyncPolicy, excludedDirectories: string[], monitor?: WebDavSyncMonitor): Promise<void>;
  removeSyncPolicy(repoId: string): Promise<void>;
  checkRemoteChanges(): Promise<RepoRemoteChange[]>;
  syncRepos(repoIds: string[], triggerReason: SyncTriggerReason, trashFile?: OrgFileRef): Promise<RepoSyncResult[]>;
  constructor();
  getSettings(): Promise<CoreSettings>;
  setSettings(settings: CoreSettings): Promise<void>;
  setTodoDefaults(settings: string): Promise<void>;
  setPreviewRoot(root: string): Promise<void>;
  createConflictPreview(request: ConflictPreviewRequest): Promise<ConflictPreview>;
  fileAt(path: TaskPath): Promise<OrgFile>;
  repos(): Promise<Repo[]>;
  addRepo(rootDirectory: string): Promise<Repo>;
  configureRepositoryRoots(roots: string[]): Promise<RepositoryRootStatus[]>;
  // 打包未排除仓库的 Org 文件与配置 YAML 为 zip；仓库清单由 Core 扫描，宿主提供配置、输出路径与排除的仓库 ID（JSON 数组）。
  backupPack(configYaml: string, outputPath: string, excludedRepositoryIds: string): Promise<BackupPackResult>;
  // 删除给定仓库根目录并注销全部仓库与同步绑定；根目录为 JSON 数组，配置文件由宿主重建。
  resetWorkspace(rootDirectories: string): Promise<void>;
  removeRepo(rootDirectory: string): Promise<void>;
  validateRepository(rootDirectory: string): Promise<void>;
  query(queries: CoreQuery[], repositoryBindings?: QueryRepositoryBinding[]): Promise<CoreQueryResult[]>;
  subscribeQuery(requests: QuerySubscriptionRequest[]): Promise<QuerySubscriptionStart[]>;
  querySubscriptionStatus(subscriptionId: number): Promise<QuerySubscriptionStatus>;
  unsubscribeQuery(subscriptionId: number): void;
  refileTargets(query?: RefileTargetQuery): Promise<RefileTarget[]>;
  // Core 按文件调度修改，等待前序查询；Promise 在提交事件处理后完成。
  executeTaskOperations(group: TaskOperationGroup): Promise<void>;
  taskMergeOperations(request: TaskMergeRequest): Promise<TaskMergePlan>;
  taskStructureOperations(request: TaskStructureRequest): Promise<TaskOperationGroup>;
  watchNotifications(monitor: NotificationUpdateMonitor, scope?: string[] | NotificationScope): Promise<void>;
  stopWatchingNotifications(): void;
  watchExternalFileChanges(monitor: ExternalFileMonitor): Promise<number>;
  stopWatchingExternalFileChanges(subscriptionId: number): void;
  watchDataChanges(monitor: DataChangeMonitor): Promise<number>;
  stopWatchingDataChanges(subscriptionId: number): void;
}

export class Repo {
  private constructor();
  file(path: string): Promise<OrgFile>;
  loadFiles(ignoreFiles?: string[]): Promise<OrgFile[]>;
  readonly id: string;
  readonly rootDirectory: string;
  readonly fullPath: TaskPath;
  load(): Promise<void>;
  reset(): Promise<void>;
  history(): Promise<SyncRecord[]>;
  historyDetail(syncId: string): Promise<SyncRecordDetail>;
  lastEffectSync(): Promise<SyncRecord | null>;
  historyFile(target: HistoryFileTarget): Promise<OrgFile>;
  conflicts(): Promise<ConflictSync[]>;
}

export interface OrgFileMetadata {
  readonly orderKey?: QueryOrderPart[];
  readonly priorityOptions: TaskPriority[];
  readonly defaultPriority: TaskPriority;
  taskPriorityOf(category: PeriodCategory): TaskPriority | null;
  taskStateOf(category: TaskStateCategory): TaskState | null;
  project(): string | null;
  readonly projectName: string | null;
  readonly category: string | null;
  readonly repoId: string;
  readonly path: string;
  readonly title: string | null;
  readonly titleParts: TitlePart[];
  readonly tagOptions: string[];
  readonly tagGroups: string[][];
  readonly tagRows: string[][];
  readonly isIgnore: boolean;
  readonly hasConflict: boolean;
  readonly taskStateCounts: TaskStateCount[];
  readonly byteLength: number;
  readonly modifiedAt: number | null;
  readonly fileVersion: string;
  readonly headerEntries: FileHeaderEntry[];
}


export interface ConflictSync { syncId: string; paths: string[]; }


export interface SourcePosition { line: number; column: number; byte_offset: number; }
export interface SourceRange { start: SourcePosition; end: SourcePosition; }
export type PeriodCategory = 'Hight' | 'Middle' | 'Low';
export interface TaskPriority { name: string; category: PeriodCategory | null; }

export type TaskStateCategory = 'Todo' | 'Doing' | 'Wait' | 'Done' | 'Cancel';
export interface TaskState { name: string; category: TaskStateCategory | null; }
export interface TaskStateCount { readonly state: string; readonly category: TaskStateCategory | null; readonly count: number; }
export interface CoreSettings { additionStates: TaskState[]; }

export interface TodoDeclaration { keyword: string; value: string; range: SourceRange; }
export interface TodoStateMetadata {
  name: string;
  kind: 'pending' | 'done';
  category: TaskStateCategory | null;
  fastKey: string | null;
  enterLog: 'time' | 'note' | null;
  leaveLog: 'time' | 'note' | null;
}
export interface TodoWorkflow { kind: 'sequence' | 'type'; states: TodoStateMetadata[]; }
export interface TodoMetadata {
  source: 'globalDefault' | 'inBuffer';
  declarations: TodoDeclaration[];
  workflows: TodoWorkflow[];
  pendingKeywords: string[];
  initialState: string | null;
}

export function formatOrgLink(value: LinkValue): Promise<string>;
export interface ArticleSection { id: string; title: string; level: number; target: string | null; }
export interface ReadingArticle { html: string; sections: ArticleSection[]; images: string[]; }
export function renderArticle(source: Uint8Array): Promise<ReadingArticle>;
export function defaultTodoSettings(): Promise<string>;
export function defaultTaskStates(): Promise<TaskState[]>;
export function defaultSyncOptions(): Promise<SyncOptions>;
export function normalizeSyncOptions(options: SyncOptions): Promise<SyncOptions>;

export interface HistoryFileTarget { syncId: string; path: string; resolved: boolean; }

export type ConflictTarget = { type: 'existing'; data: TaskPath } | { type: 'insert'; data: TaskPosition } | { type: 'replaceMain' };
export interface ConflictPreviewRequest { file: TaskPath; conflictId: string; sourceVersion: string; }
export interface FileConflict {
  id: string; title: string; reason: string; sourceRange: SourceRange;
  availableActions: ('discard' | 'useLocal')[]; suggestedTarget: ConflictTarget | null; requiresTarget: boolean;
  displayAnchor: SourceRange | null; displayAtTarget: boolean; candidateContent: string; candidateHtml: string;
}
export interface ConflictPreviewDiffLine { kind: 'context' | 'added' | 'removed'; beforeLine: number | null; afterLine: number | null; text: string; }
export interface ConflictPreviewChange {
  kind: 'insert' | 'delete' | 'replace' | 'move'; field: 'todo' | 'priority' | 'title' | 'tagsAdded' | 'tagsRemoved' | 'schedule' | 'deadline' | 'closed' | 'text' | 'logAdded' | 'logDeleted' | 'record' | 'document'; area: 'main' | 'conflictMaterial';
  before: SourceRange | null; after: SourceRange | null; beforePath: TaskPath | null; afterPath: TaskPath | null;
  lines: ConflictPreviewDiffLine[];
}
export interface ConflictPreviewChanges { sourceVersion: string; previewVersion: string; changes: ConflictPreviewChange[]; }
export interface ConflictPreviewFinishOptions { previewVersion: string; }
export interface ConflictPreviewProjectionRequest { conflictId: string; previewVersion: string; target?: ConflictTarget; }
export interface ConflictPreviewProjection {
  conflictId: string; workingVersion: string; status: 'ready' | 'targetRequired' | 'unavailable';
  beforeText: string; afterText: string; content: string; renderedHtml: string; changes: ConflictPreviewChanges;
}
export class ConflictPreview {
  private constructor();
  readonly id: string;
  readonly fullPath: TaskPath;
  readonly sourcePath: TaskPath;
  readonly sourceVersion: string;
  readonly conflictId: string;
  file(): Promise<OrgFile>;
  sourceFile(): Promise<OrgFile>;
  conflicts(): Promise<FileConflict[]>;
  changes(): Promise<ConflictPreviewChanges>;
  project(request: ConflictPreviewProjectionRequest): Promise<ConflictPreviewProjection>;
  finish(options: ConflictPreviewFinishOptions): Promise<TaskOperationGroup>;
  discard(): Promise<void>;
}

export interface ConfigurationValidation {
  todoDefaults?: string;
  coreSettings?: CoreSettings;
}
export function validateConfiguration(request: ConfigurationValidation): Promise<CoreSettings>;
export function encodeConfigurationYaml(document: object): Promise<string>;
export function decodeConfigurationYaml(source: string): Promise<object>;
// 解包备份 zip：Org 文件由 Core 写回记录的仓库目录，返回包内配置 YAML。
export function unpackBackup(zipPath: string): Promise<string>;
