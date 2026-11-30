import { ReminderManager } from '../services/ReminderManager'
import { AppDataManager } from '../services/AppDataManager'
import { DataSetManager } from '../services/DataSetManager'
import { NativeCoreService } from '../services/NativeCoreService'
import { NotificationManager } from '../services/NotificationManager'
import { PageNavigator, primaryPage } from '../services/PageNavigator'
import { PagePath, PageRoute } from '../services/PagePath'
import { entryNavigation } from '../services/EntryNavigation'
// 应用入口

import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { LegacySyncScheduleService } from '../services/LegacySyncScheduleService'
import { BackgroundRepositorySyncService } from '../services/BackgroundRepositorySyncService'
import { RepositorySyncService, SyncStartPolicy, emptyRepositorySyncState } from '../services/RepositorySyncService'
import { UiColor } from '../ui/Theme'
import { DeviceBadgeService } from '../services/DeviceBadgeService'
import { NotificationPermissionService } from '../services/NotificationPermissionService'
import { SystemRepositoryService } from '../services/SystemRepositoryService'
import { AppLinkManager } from '../services/AppLinkService'
import { prepareOnboarding } from '../services/OnboardingService'
import { PrivacyConsentService, privacyStorage } from '../services/PrivacyConsentService'

interface MainPageStorage { entryView?: string; entryMemoCreate?: boolean; entryMemoId?: string }

export default class EntryAbility extends UIAbility {
  private mainStage: window.WindowStage | undefined = undefined
  private initialPath: PagePath = new PagePath([primaryPage('today')])
  private foreground: boolean = false
  private contentReady: boolean = false
  private startupSyncRequested: boolean = false
  private onboarding: Promise<PageRoute | undefined> | undefined = undefined
  private hasDestination: boolean = false

  private privacyCheck: Promise<boolean> | undefined = undefined
  private startup: Promise<void> | undefined = undefined
  private destroyed = false

  async onCreate(want: Want, launchParam: AbilityConstant.LaunchParam) {
    this.readDestination(want)
    this.privacyCheck = PrivacyConsentService.accepted(this.context)
    if (await this.privacyCheck && !this.destroyed) await this.startApplication()
  }

  private startApplication(): Promise<void> {
    if (!this.startup) {
      this.startup = this.initialize()
      if (this.foreground) this.resumeForeground()
    }
    return this.startup
  }

  protected applicationReady(): void {}

  private async initialize(): Promise<void> {
    NativeCoreService.start()
    AppLinkManager.shared.start(this.context)
    this.onboarding = SystemRepositoryService.ensure(this.context).then(() => prepareOnboarding(this.context))
      .catch((error: Error): undefined => { console.error(`初始化新手引导失败：${error.message}`); return undefined })
    await this.onboarding
    if (this.destroyed) return
    AppDataManager.shared(this.context).start().catch((error: Error): void => { console.error(`初始化共享数据失败：${error.message}`) })
    try { this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK) }
    catch (error) { console.error('设置应用深色模式失败') }
    if (!AppStorage.has('repositorySync')) AppStorage.setOrCreate('repositorySync', emptyRepositorySyncState())
    NotificationManager.start(this.context).catch((error: Error): void => { console.error(`初始化通知失败：${error.message}`) })
    await LegacySyncScheduleService.remove()
    if (!this.destroyed) this.applicationReady()
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam) {
    if (!this.readDestination(want) || !this.mainStage) return
    this.loadMainPage(this.mainStage)
  }

  protected destination(want: Want): PagePath | undefined { return entryNavigation(want) }

  private readDestination(want: Want): boolean {
    // 备份 URI 由设置页在主窗口内消费；Router 参数不传递给初始加载页面。
    const backupImportUri = want.parameters?.backupImportUri
    if (typeof backupImportUri === 'string' && backupImportUri.startsWith('file://')) {
      AppStorage.setOrCreate('backupImportUri', backupImportUri)
    }
    const path = this.destination(want)
    if (!path) return false
    this.hasDestination = true
    this.initialPath = path
    return true
  }

  private loadMainPage(stage: window.WindowStage) {
    this.contentReady = false
    PageNavigator.shared.start(this.context)
    const path = this.initialPath
    const page = path.current
    PageNavigator.shared.restore(path)
    const data: MainPageStorage = { entryView: undefined,
      entryMemoCreate: page.params?.create, entryMemoId: page.params?.memoId }
    const storage = new LocalStorage(data)
    stage.loadContent(page.url, storage, (err) => {
      if (err && err.code !== 0) {
        console.error('加载页面失败:', JSON.stringify(err))
        return
      }
      this.applyWindowBackground(stage)
      this.contentReady = true
      this.startStartupSync()
      this.activateForegroundFeatures()
    })
  }

  private applyWindowBackground(stage: window.WindowStage): void {
    try {
      // 页面加载后，背景色也会用于系统栏下方的窗口区域。
      stage.getMainWindowSync().setWindowBackgroundColor(UiColor.surface)
    } catch (error) {
      console.error('设置主窗口背景失败')
    }
  }

  async onWindowStageCreate(windowStage: window.WindowStage) {
    try {
      const mainWindow = await windowStage.getMainWindow()
      await mainWindow.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000',
        statusBarContentColor: UiColor.text,
        navigationBarContentColor: UiColor.text
      })
      const accepted = this.startup !== undefined || await (this.privacyCheck ?? PrivacyConsentService.accepted(this.context))
      if (this.destroyed) return
      if (accepted) await this.openApplication(windowStage)
      else {
        const storage = privacyStorage((): void => {
          this.openApplication(windowStage).catch((): void => { console.error('初始化应用窗口失败') })
        }, (): void => {
          this.context.terminateSelf().catch((): void => { console.error('退出应用失败') })
        })
        await windowStage.loadContent('pages/PrivacyConsent', storage)
        this.applyWindowBackground(windowStage)
      }
    } catch (error) { console.error('初始化应用窗口失败') }
  }

  private async openApplication(stage: window.WindowStage): Promise<void> {
    if (this.destroyed) return
    this.startApplication().catch((): void => { console.error('初始化应用服务失败') })
    const onboarding = this.hasDestination ? undefined : await this.onboarding
    if (this.destroyed) return
    if (onboarding && !this.hasDestination) this.initialPath = new PagePath([onboarding])
    this.mainStage = stage
    this.loadMainPage(stage)
  }

  private activateForegroundFeatures(): void {
    if (!this.foreground || !this.contentReady) return
    NotificationPermissionService.enterForeground()
    ReminderManager.refresh().catch((error: Error): void => { console.error(`刷新任务提醒失败：${error.message}`) })
  }

  private startStartupSync(): void {
    if (!this.foreground || !this.contentReady || this.startupSyncRequested) return
    this.startupSyncRequested = true
    RepositorySyncService.start(this.context, { source: 'startup', policy: SyncStartPolicy.Reuse })
  }

  onForeground(): void {
    this.foreground = true
    if (this.startup) this.resumeForeground()
  }

  private resumeForeground(): void {
    NotificationManager.resume()
    this.startStartupSync()
    DeviceBadgeService.start(this.context)
    AppDataManager.shared(this.context).start().catch((error: Error): void => { console.error(`恢复共享数据失败：${error.message}`) })
    if (NotificationManager.hasMissingRepository()) {
      DataSetManager.reloadRepositories().catch((error: Error): void => { console.error(`重新加载存储库失败：${error.message}`) })
    }
    this.activateForegroundFeatures()
  }

  onBackground(): void {
    this.foreground = false
    if (!this.startup) return
    NotificationPermissionService.stop()
    DeviceBadgeService.stop()
    BackgroundRepositorySyncService.start(this.context)
  }

  onDestroy(): void {
    this.destroyed = true
    this.foreground = false
    this.mainStage = undefined
    if (!this.startup) return
    AppLinkManager.shared.stop()
    DeviceBadgeService.close()
    AppDataManager.close().catch((): void => { console.error('关闭共享数据失败') })
    PageNavigator.shared.close().catch((): void => { console.error('关闭页面导航失败') })
    NotificationManager.stop()
    this.contentReady = false
    NotificationPermissionService.stop()
  }
}
