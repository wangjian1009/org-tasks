import { localizedText } from '../ui/LocalizedText'
import { Context, common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { fileIo, fileUri, picker } from '@kit.CoreFileKit'
import { systemShare } from '@kit.ShareKit'
import { preferences } from '@kit.ArkData'
import { decodeConfigurationYaml, encodeConfigurationYaml, defaultTodoSettings,
  validateConfiguration, normalizeSyncOptions,
  CoreSettings } from 'liborg_tasks_harmony.so'
import { AppConfig, AppLinkAssociation, DEFAULT_CONFIG, RepoConfig } from '../models/OrgTask'
import { isSystemRepository, SYSTEM_REPOSITORY_ID } from '../models/SystemRepository'
import { AppConfigService, validateEntryFile } from './AppConfigService'
import { SystemRepositoryService } from './SystemRepositoryService'
import { forgetOnboarding } from './OnboardingService'
import { localDate, repositoryLabel } from '../ui/Theme'
import { RegionOrder } from '../ui/RegionOrderPresentation'
import { REGION_ORDER_KEY, RegionOrderService, validRegionOrder } from './RegionOrderService'
import { APP_LINK_ASSOCIATIONS_KEY, AppLinkManager } from './AppLinkService'
import { DEFAULT_TRASH_RETENTION_DAYS, TRASH_RETENTION_KEY, TrashSettingsService } from './TrashSettingsService'
import { TaskReminderConfiguration, TaskReminderSettings } from './TaskReminderSettings'
import { DEFAULT_EVENT_DURATION_MINUTES } from './CalendarEventProjection'
import { ReminderManager } from './ReminderManager'
import { CredentialService } from './CredentialService'
import { CoreBackupPackResult, NativeCoreService, unpackBackup } from './NativeCoreService'
import { RepositorySyncService } from './RepositorySyncService'

const FORMAT = 'org-tasks-config'
const VERSION = 1
const MAX_BYTES = 64 * 1024
export const BACKUP_FILE_EXTENSION = '.zip'
const STAGED_BACKUP_NAME = 'backup' + BACKUP_FILE_EXTENSION


export interface TransferRepository {
  id: string
  name: string
  rootDirectory: string
  webdavEnabled: boolean
  webdavUrl: string
  webdavUsername: string
  excludedDirectories: string[]
}

interface TransferSettings {
  repos: TransferRepository[]
  inboxFile: string
  inboxRepoId: string
  somedayFile: string
  somedayRepoId: string
  memoFile: string
  memoRepoId: string
  calendarName: string
  todoDefaults: string
  coreSettings: CoreSettings
  fileDisplayMode: 'rendered' | 'source'
  preferences?: BackupPreferences
}

interface BackupPreferences {
  reminders: TaskReminderConfiguration
  trashRetentionDays: number
  appLinkAssociations: AppLinkAssociation[]
  regionOrder: RegionOrder | null
}

export interface ConfigDocument {
  format: string
  version: number
  settings: TransferSettings
}

interface ImportPlan {
  config: AppConfig
  warnings: string[]
}

interface EntryTarget {
  file: string
  repoId: string
}

// 启用同步的仓库不进入备份，其文件入口绑定一并留空，导入后重新绑定。
function exportedTarget(file: string, repoId: string, ids: Set<string>): EntryTarget {
  return ids.has(repoId) ? { file, repoId } : { file: '', repoId: '' }
}

function checkSize(text: string): void {
  if (text.length > MAX_BYTES || util.TextEncoder.create().encodeInto(text).length > MAX_BYTES) {
    throw new Error(localizedText($r('app.string.text_profile_cannot_exceed_64_kb')))
  }
}

function looksLikeConfiguration(text: string): boolean {
  return /^\uFEFF?(?:format|"format"|'format')[ \t]*:[ \t]*(?:org-tasks-config|"org-tasks-config"|'org-tasks-config')[ \t]*(?:#[^\r\n]*)?\r?$/m.test(text)
}

async function decodeConfiguration(text: string): Promise<ConfigDocument> {
  checkSize(text)
  if (!looksLikeConfiguration(text)) throw new Error(localizedText($r('app.string.text_no_org_tasks_recognized_yaml_configuration')))
  const doc = await decodeConfigurationYaml(text) as ConfigDocument
  if (!doc || doc.format !== FORMAT) throw new Error(localizedText($r('app.string.text_org_tasks_configuration_not_recognized')))
  if (doc.version !== VERSION) throw new Error(localizedText($r('app.string.text_the_org_tasks_of_this_version_cannot')))
  const settings = doc.settings
  if (!settings || !Array.isArray(settings.repos) ||
    ![settings.inboxFile, settings.inboxRepoId, settings.somedayFile, settings.somedayRepoId,
      settings.memoFile, settings.memoRepoId, settings.calendarName, settings.todoDefaults]
      .every((value: string): boolean => typeof value === 'string') ||
    (settings.fileDisplayMode !== 'rendered' && settings.fileDisplayMode !== 'source') ||
    !Array.isArray(settings.coreSettings?.additionStates) ||
    settings.coreSettings.additionStates.some(state => !state || typeof state.name !== 'string' ||
      (state.category !== null && !['Todo', 'Doing', 'Wait', 'Done', 'Cancel'].includes(state.category)))) {
    throw new Error(localizedText($r('app.string.text_set_fields_missing_or_wrong_type')))
  }
  const ids = new Set<string>()
  const roots = new Set<string>()
  for (const repo of settings.repos) {
    if (!repo || ![repo.id, repo.name, repo.rootDirectory, repo.webdavUrl, repo.webdavUsername]
      .every((value: string): boolean => typeof value === 'string') ||
      typeof repo.webdavEnabled !== 'boolean' || !Array.isArray(repo.excludedDirectories) ||
      !repo.excludedDirectories.every((value: string): boolean => typeof value === 'string')) {
      throw new Error(localizedText($r('app.string.text_missing_or_misdirected_repository_fields')))
    }
    repo.rootDirectory = normalizedRoot(repo.rootDirectory)
    repo.webdavUrl = repo.webdavUrl.trim()
    repo.webdavUsername = repo.webdavUsername.trim()
    if (!repo.id.trim() || repo.id === SYSTEM_REPOSITORY_ID || ids.has(repo.id) || roots.has(repo.rootDirectory)) {
      throw new Error(localizedText($r('app.string.text_the_repository_identification_and_directory_in_the')))
    }
    if ((repo.webdavUrl || repo.webdavEnabled) && !shareableWebDavUrl(repo.webdavUrl) ||
      (repo.webdavEnabled && !repo.webdavUsername)) {
      throw new Error(localizedText($r('app.string.text_webdav_configuration_requires_https_directory_address_and')))
    }
    ids.add(repo.id)
    roots.add(repo.rootDirectory)
  }
  validateTarget(settings.inboxFile, settings.inboxRepoId, localizedText($r('app.string.text_inbox')), ids)
  validateTarget(settings.somedayFile, settings.somedayRepoId, localizedText($r('app.string.text_someday')), ids)
  validateTarget(settings.memoFile, settings.memoRepoId, localizedText($r('app.string.text_notes')), ids)
  const prefs = settings.preferences
  if (prefs !== undefined && (!prefs || typeof prefs.reminders?.enabled !== 'boolean' ||
    !Number.isInteger(prefs.reminders.eventDurationMinutes) ||
    prefs.reminders.eventDurationMinutes < 1 || prefs.reminders.eventDurationMinutes > 1440 ||
    !Number.isInteger(prefs.trashRetentionDays) || prefs.trashRetentionDays < 1 || prefs.trashRetentionDays > 3650 ||
    !Array.isArray(prefs.appLinkAssociations) || prefs.appLinkAssociations.some(item =>
      !item || typeof item.name !== 'string' || !item.name.trim() ||
      typeof item.bundleName !== 'string' || !item.bundleName.trim()) ||
    (prefs.regionOrder !== null && !validRegionOrder(prefs.regionOrder)))) {
    throw new Error(localizedText($r('app.string.text_application_preferences_for_backup_are_invalid')))
  }
  return doc
}

function validateTarget(path: string, id: string, name: string, ids: Set<string>): void {
  validateEntryFile(path)
  if ((path.trim() || id) && (!path.trim() || !ids.has(id))) {
    throw new Error(name + localizedText($r('app.string.text_repository_and_file_in_configuration_must_be')))
  }
}

function normalizedRoot(path: string): string {
  const trimmed = path.trim()
  const components = trimmed.split('/').filter((part: string): boolean => part.length > 0 && part !== '.')
  if (!trimmed.startsWith('/') || components.length === 0 || components.includes('..') || /[\x00-\x1f\x7f]/.test(trimmed)) {
    throw new Error(localizedText($r('app.string.text_the_repository_directory_must_be_the_absolute')))
  }
  return '/' + components.join('/')
}

function shareableWebDavUrl(url: string): boolean {
  return /^https:\/\/[^/?#@\\\s]+(?:\/[^?#\\\s]*)?$/.test(url)
}

function exportRepository(repo: RepoConfig): TransferRepository {
  const url = shareableWebDavUrl(repo.webdavUrl) ? repo.webdavUrl : ''
  return { id: repo.id, name: repo.name, rootDirectory: repo.rootDirectory,
    webdavEnabled: repo.webdavEnabled && !!url && !!repo.webdavUsername, webdavUrl: url,
    webdavUsername: repo.webdavUsername, excludedDirectories: repo.excludedDirectories }
}

export class ConfigTransfer {
  static async selectFile(context: common.UIAbilityContext): Promise<string | undefined> {
    const options = new picker.DocumentSelectOptions()
    options.maxSelectNumber = 1
    const label = localizedText($r('app.string.text_backup_file'))
    options.fileSuffixFilters = [`${label}|${BACKUP_FILE_EXTENSION}`]
    const files = await new picker.DocumentViewPicker(context).select(options)
    return files[0]
  }

  static async exportText(context: Context): Promise<string> {
    const config = await AppConfigService.load(context, false)
    const exported = config.repos.filter(repo => !isSystemRepository(repo) && !repo.webdavEnabled).map(exportRepository)
    const ids = new Set(exported.map((repo: TransferRepository): string => repo.id))
    const inbox = exportedTarget(config.inboxFile, config.inboxRepoId, ids)
    const someday = exportedTarget(config.somedayFile, config.somedayRepoId, ids)
    const memo = exportedTarget(config.memoFile, config.memoRepoId, ids)
    const prefs: BackupPreferences = {
      reminders: await TaskReminderSettings.load(context),
      trashRetentionDays: await TrashSettingsService.retentionDays(context),
      appLinkAssociations: await AppLinkManager.shared.load(context, true),
      regionOrder: await RegionOrderService.load(context)
    }
    const document: ConfigDocument = { format: FORMAT, version: VERSION, settings: {
      repos: exported, inboxFile: inbox.file, inboxRepoId: inbox.repoId,
      somedayFile: someday.file, somedayRepoId: someday.repoId,
      memoFile: memo.file, memoRepoId: memo.repoId, calendarName: config.calendarName,
      todoDefaults: config.todoDefaults, coreSettings: config.coreSettings, fileDisplayMode: config.fileDisplayMode,
      preferences: prefs
    } }
    const encoded = await encodeConfigurationYaml(document)
    checkSize(encoded)
    return encoded
  }

  // 打包应用配置与未启用同步仓库的 Org 文件；仓库与文件清单由 Core 扫描，宿主提供输出路径与排除的仓库。
  static async packBackup(context: Context, outputPath: string): Promise<CoreBackupPackResult> {
    const config = await AppConfigService.load(context, false)
    const workspace = await NativeCoreService.workspaceFor(config.repos, config.todoDefaults, config.coreSettings)
    const syncedRoots = new Set(config.repos.filter((repo: RepoConfig): boolean => repo.webdavEnabled)
      .map((repo: RepoConfig): string => repo.rootDirectory))
    const excluded: string[] = []
    for (const repo of await workspace.repos()) {
      if (syncedRoots.has(repo.rootDirectory)) excluded.push(repo.id)
    }
    return await workspace.backupPack(await ConfigTransfer.exportText(context), outputPath, excluded)
  }

  // 解包备份：Org 文件由 Core 写回记录的仓库目录，配置写入应用设置后返回待处理提示。
  static async importBackup(context: Context, zipPath: string): Promise<string[]> {
    const document = await decodeConfiguration(await unpackBackup(zipPath))
    const warnings: string[] = []
    await ConfigTransfer.writeConfiguration(context, document.settings.preferences,
      async (current: AppConfig): Promise<AppConfig> => {
        const plan = await ConfigTransfer.plan(context, current, document)
        for (const warning of plan.warnings) warnings.push(warning)
        return plan.config
      })
    return warnings
  }

  // 重置回到初始状态：删除沙箱内仓库目录、注销全部仓库并恢复默认配置；外部目录只解除登记，密码箱凭据保留。
  static reset(context: Context): Promise<void> {
    const defaults: BackupPreferences = {
      reminders: { enabled: false, eventDurationMinutes: DEFAULT_EVENT_DURATION_MINUTES },
      trashRetentionDays: DEFAULT_TRASH_RETENTION_DAYS, appLinkAssociations: [], regionOrder: null
    }
    return ConfigTransfer.writeConfiguration(context, defaults, async (current: AppConfig): Promise<AppConfig> => {
      const todoDefaults = await defaultTodoSettings()
      const sandbox = context.filesDir + '/'
      const roots: string[] = []
      for (const repo of current.repos) {
        if (repo.rootDirectory.startsWith(sandbox)) roots.push(repo.rootDirectory)
      }
      await NativeCoreService.resetWorkspace(roots)
      // 系统仓库目录随重置删除，重建目录与废纸篓模板后再登记，新手引导文件由下次启动补齐。
      SystemRepositoryService.invalidate()
      await forgetOnboarding(context)
      const repos = [await SystemRepositoryService.ensure(context)]
      await NativeCoreService.workspaceFor(repos, todoDefaults, DEFAULT_CONFIG.coreSettings)
      return { repos, todoDefaults, coreSettings: DEFAULT_CONFIG.coreSettings,
        inboxFile: '', inboxRepoId: '', somedayFile: '', somedayRepoId: '', memoFile: '', memoRepoId: '',
        calendarName: DEFAULT_CONFIG.calendarName, fileDisplayMode: DEFAULT_CONFIG.fileDisplayMode }
    }, true)
  }

  private static writeConfiguration(context: Context, prefs: BackupPreferences | undefined,
    configuration: (current: AppConfig) => Promise<AppConfig>, reset: boolean = false): Promise<void> {
    return RepositorySyncService.changeConfiguration(async (): Promise<void> => {
      const values = new Map<string, preferences.ValueType | undefined>()
      let previousReminder: TaskReminderConfiguration | undefined
      if (prefs) {
        values.set(TRASH_RETENTION_KEY, reset ? undefined : prefs.trashRetentionDays)
        values.set(APP_LINK_ASSOCIATIONS_KEY, prefs.appLinkAssociations.length ? JSON.stringify(prefs.appLinkAssociations) : undefined)
        values.set(REGION_ORDER_KEY, prefs.regionOrder ? JSON.stringify(prefs.regionOrder) : undefined)
        previousReminder = await TaskReminderSettings.load(context)
        await TaskReminderSettings.save(context, { enabled: prefs.reminders.enabled,
          eventDurationMinutes: prefs.reminders.eventDurationMinutes })
      }
      try {
        await AppConfigService.restore(context, configuration, values)
      } catch (error) {
        if (previousReminder) await TaskReminderSettings.save(context, { enabled: previousReminder.enabled,
          eventDurationMinutes: previousReminder.eventDurationMinutes })
        if (reset) {
          const current = await AppConfigService.load(context, false)
          await NativeCoreService.workspaceFor(current.repos, current.todoDefaults, current.coreSettings)
        }
        throw error as Error
      }
      if (prefs) {
        AppLinkManager.shared.invalidateAssociations()
        RegionOrderService.publish(prefs.regionOrder)
        await ReminderManager.refresh('设置变更')
      }
    })
  }

  private static async plan(context: Context, current: AppConfig, document: ConfigDocument): Promise<ImportPlan> {
    const settings = document.settings
    const coreSettings = await validateConfiguration({ todoDefaults: settings.todoDefaults, coreSettings: settings.coreSettings })
    const repoIds = new Map<string, string>()
    const warnings: string[] = []
    const repos = current.repos.slice()
    for (const imported of settings.repos) {
      const existing = repos.find(repo => repo.rootDirectory.replace(/\/+$/, '') === imported.rootDirectory)
      if (existing && isSystemRepository(existing)) throw new Error(localizedText($r('app.string.text_system_repository_is_managed_by_application')))
      if (existing?.webdavCleanupPending) throw new Error(localizedText($r('app.string.text_please_finish_first')) + repositoryLabel(existing) + localizedText($r('app.string.text_synchronise_message_cleanup')))
      const sameAccount = existing?.webdavUrl === imported.webdavUrl && existing?.webdavUsername === imported.webdavUsername
      if (existing && ((existing.webdavEnabled && !imported.webdavEnabled) ||
        ((existing.webdavEnabled || existing.webdavUsername) && !sameAccount))) {
        throw new Error(localizedText($r('app.string.text_please_handle_this_first_in_the_repository')) + repositoryLabel(existing) + localizedText($r('app.string.text_webdav_connection_changes')))
      }
      const options = await normalizeSyncOptions({ excludedDirectories: imported.excludedDirectories })
      const repo = existing ?? AppConfigService.newRepository(imported.rootDirectory)
      const restored: RepoConfig = {
        id: repo.id, name: imported.name, rootDirectory: repo.rootDirectory,
        webdavEnabled: repo.webdavEnabled, webdavUrl: imported.webdavUrl, webdavUsername: imported.webdavUsername,
        webdavPassword: '', excludedDirectories: options.excludedDirectories
      }
      const availableId = /^[a-zA-Z0-9_-]{1,64}$/.test(imported.id) && !repos.some(item => item.id === imported.id)
      if ((existing?.id === imported.id && !existing.webdavUrl) || (!existing && availableId)) {
        if (imported.webdavUrl) {
          restored.webdavPassword = await CredentialService.passwordFor(imported.webdavUrl, imported.webdavUsername)
        }
        if (!existing && (restored.webdavPassword || restored.rootDirectory === context.filesDir + '/repositories/' + imported.id)) {
          restored.id = imported.id
        }
        restored.webdavEnabled = imported.webdavEnabled && !!restored.webdavPassword
      }
      repoIds.set(imported.id, restored.id)
      if (existing) repos[repos.indexOf(existing)] = restored
      else repos.push(restored)
      if (imported.webdavEnabled && !restored.webdavEnabled) {
        warnings.push(localizedText($r('app.string.config_import_webdav_password'), repositoryLabel(restored)))
      }
      try {
        if (!(await fileIo.stat(restored.rootDirectory)).isDirectory()) throw new Error()
      } catch (_) {
        warnings.push(localizedText($r('app.string.config_import_local_folder'), repositoryLabel(restored)))
      }
    }
    const config: AppConfig = {
      repos, coreSettings, inboxFile: settings.inboxFile, inboxRepoId: repoIds.get(settings.inboxRepoId) ?? '',
      somedayFile: settings.somedayFile, somedayRepoId: repoIds.get(settings.somedayRepoId) ?? '',
      memoFile: settings.memoFile, memoRepoId: repoIds.get(settings.memoRepoId) ?? '',
      calendarName: settings.calendarName, todoDefaults: settings.todoDefaults, fileDisplayMode: settings.fileDisplayMode
    }
    return { config, warnings }
  }

  // 在应用缓存中创建一次性备份目录；创建失败按无法读写备份文件处理。
  private static async stagingDirectory(context: Context): Promise<string> {
    try {
      return await fileIo.mkdtemp(context.cacheDir + '/org-tasks-backup-XXXXXX')
    } catch (_) {
      throw new Error(localizedText($r('app.string.text_couldn_t_read_the_settings_file_check')))
    }
  }

  // 系统选择器只授予 URI；复制到应用缓存后 Core 才能按路径解包。
  static async stageBackup(context: Context, uri: string): Promise<string> {
    const directory = await ConfigTransfer.stagingDirectory(context)
    const path = directory + '/' + STAGED_BACKUP_NAME
    let source: fileIo.File | undefined = undefined
    try {
      source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY)
      if (!(await fileIo.stat(source.fd)).isFile()) throw new Error(localizedText($r('app.string.text_couldn_t_read_the_settings_file_check')))
      await fileIo.copyFile(source.fd, path)
      return path
    } catch (_) {
      await ConfigTransfer.discardStaged(path)
      throw new Error(localizedText($r('app.string.text_couldn_t_read_the_settings_file_check')))
    } finally {
      if (source) {
        try { await fileIo.close(source) }
        catch (_) { /* 复制失败时缓存目录已清理。 */ }
      }
    }
  }

  // 清理缓存中的备份副本；目录已被系统清理时忽略。
  static async discardStaged(path: string): Promise<void> {
    const directory = path.substring(0, path.lastIndexOf('/'))
    try { await fileIo.rmdir(directory) } catch (_) { /* 缓存目录可能已不存在。 */ }
  }

  // 导出使用的缓存 zip 路径；文件名以设备本地时间命名。
  static async backupPath(context: Context, title: string): Promise<string> {
    const directory = await ConfigTransfer.stagingDirectory(context)
    return directory + '/' + title + BACKUP_FILE_EXTENSION
  }

  // 把缓存中的备份写入系统文档保存器选择的目标。
  static async saveBackup(uri: string, zipPath: string): Promise<void> {
    let destination: fileIo.File | undefined = undefined
    try {
      destination = await fileIo.open(uri, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC)
      await fileIo.copyFile(zipPath, destination.fd)
    } catch (_) {
      throw new Error(localizedText($r('app.string.text_writing_profile_failed')))
    } finally {
      if (destination) {
        try { await fileIo.close(destination) }
        catch (_) { throw new Error(localizedText($r('app.string.text_failed_to_close_profile'))) }
      }
    }
  }

  static async shareBackup(context: common.UIAbilityContext, title: string, zipPath: string): Promise<void> {
    try {
      const data = new systemShare.SharedData({ utd: 'general.zip-archive', title, uri: fileUri.getUriFromPath(zipPath) })
      const controller = new systemShare.ShareController(data)
      await controller.show(context, { selectionMode: systemShare.SelectionMode.SINGLE })
    } catch (_) { throw new Error(localizedText($r('app.string.text_failed_to_open_system_share'))) }
  }

  static backupTitle(date: Date = new Date()): string {
    const time = [date.getHours(), date.getMinutes(), date.getSeconds()]
      .map((value: number): string => value.toString().padStart(2, '0')).join('-')
    return localizedText($r('app.string.text_backup_file_title')) + localDate(date) + '_' + time
  }
}
