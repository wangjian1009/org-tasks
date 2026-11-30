const { transpileFixture } = require('./helpers/localized-resources.cjs');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

if (process.argv.includes('--help') || process.argv.includes('-h')) {
  console.log('用法: node scripts/test-notification-permission.cjs\n验证首次通知授权、拒绝后不重复请求、前后台取消、技术失败重试、系统设置与主窗口就绪时序。');
  process.exit(0);
}
const ts = require(path.join(process.env.DEVECO_HOME || '/Applications/DevEco-Studio.app/Contents',
  'sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'));
const tick = () => new Promise(resolve => setImmediate(resolve));
function deferred() {
  let resolve;
  const promise = new Promise(yes => { resolve = yes; });
  return { promise, resolve };
}
function load(name, mocks, globals = {}) {
  const filename = path.resolve('entry/src/main/ets', name + '.ets');
  const output = transpileFixture(ts, globals.source ?? fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS }
  }).outputText;
  const module = { exports: {} };
  vm.runInThisContext('(function(require,module,exports,LocalStorage,setTimeout,clearTimeout){' + output + '\n})', { filename })(name => {
    if (name.endsWith('/PagePath')) return require('./helpers/page-navigator.cjs').pagePathModule;
    if (name.endsWith('/EntryNavigation')) return require('./helpers/page-navigator.cjs').entryNavigationModule;
    if (name.endsWith('/CalendarPermissionService') && !Object.hasOwn(mocks, name)) return {CalendarPermissionService:{state:async()=> 'disabled', request:async()=>true,manage:async()=>{}}};
    if (name.endsWith('/AppLinkService')) return { AppLinkManager: { shared: { start() {}, stop() {} } },
      AppLinkService: { load: async () => [], update: async () => {}, remove: async () => {} } };
    if (name.endsWith('/SettingsAutoSave')) return {SettingsAutoSave:class{hasPending(){return false;}async flush(){}schedule(){}}};
    if (name.endsWith('/TaskReminderSettings')) return {TaskReminderSettings:{load:async()=>({enabled:false}),save:async()=>{}}};
    if (name.endsWith('/ReminderManager') && !Object.hasOwn(mocks, name)) return {ReminderManager:{start(){},stop(){},refresh:async()=>{},configuration:async()=>({enabled:false,eventDurationMinutes:5}),permissionState:async()=> 'disabled',setEnabled:async()=>{},managePermission:async()=>{},summary:()=>'',subscribe:()=>()=>{}}};
    if (name.endsWith('/SystemRepository')) return {SYSTEM_REPOSITORY_ID:'org-tasks-system',TRASH_FILE:'trash.org',isSystemRepository:repo=>repo.id==='org-tasks-system'};
    if (name.endsWith('/TrashSettingsService')) return {TrashSettingsService:{retentionDays:async()=>30}};
    if (name.endsWith('/AppDataManager')) return {AppDataManager:{shared:()=>({start:async()=>{}}),close:async()=>{}}};
    if (name.endsWith('/SystemRepositoryService')) return {SystemRepositoryService:{ensure:async()=>({id:'org-tasks-system',name:'系统仓库',rootDirectory:'/app/system-repository'})}};
    if (name.endsWith('/OnboardingService')) return { async prepareOnboarding() { return undefined; } };
    if (name.endsWith('/TrashService')) return {TrashService:{perform:async()=>{throw new Error('本用例不执行删除')}}};
    if (name.endsWith('/PageNavigator')) return require('./helpers/page-navigator.cjs').pageNavigatorMock;
    if (name.endsWith('/DangerousConfirmation')) return require('./helpers/dangerous-confirmation.cjs');
    if (Object.hasOwn(mocks, name)) return mocks[name];
    throw new Error('缺少平台替身: ' + name);
  }, module, module.exports, globals.LocalStorage, globals.setTimeout ?? setTimeout, globals.clearTimeout ?? clearTimeout);
  return module.exports;
}
function fixture(values = new Map()) {
  let enabled = false, response = 'allow', calls = 0, opens = 0, badges = 0, checks = 0;
  let gate, checkGate, flushGate, failStorage = false;
  const context = {}, events = [];
  const store = {
    async get(key, fallback) { return values.has(key) ? values.get(key) : fallback; },
    async put(key, value) { values.set(key, value); },
    async flush() {
      if (failStorage) throw new Error('保存失败');
      const current = flushGate; flushGate = undefined;
      if (current) await current.promise;
      events.push('flush');
    }
  };
  const service = load('services/NotificationPermissionService', {
    '@kit.NotificationKit': { notificationManager: {
      async isNotificationEnabled() {
        checks++;
        const current = checkGate; checkGate = undefined;
        if (current) await current.promise;
        return enabled;
      },
      async requestEnableNotification(actual) {
        assert.equal(actual, context);
        assert.equal(values.get('notificationPromptHandled'), true);
        assert.equal(events.at(-1), 'flush');
        calls++;
        const current = gate; gate = undefined;
        if (current) await current.promise;
        if (response === 'deny') throw { code: 1600004 };
        if (response === 'error') throw { code: 1600003 };
        enabled = true;
      },
      async openNotificationSettings(actual) { assert.equal(actual, context); opens++; }
    } },
    './PreferencesStore': { PreferencesStore: { async open(actual, name) {
      assert.equal(actual, context); assert.equal(name, 'org_tasks_notification'); return store;
    } } },
    './DeviceBadgeService': { DeviceBadgeService: { async refresh(actual) { assert.equal(actual, context); badges++; } } }
  }).NotificationPermissionService;
  return { service, context, values, events,
    enterForeground() { service.enterForeground(); }, manage() { return service.manage(context); }, state() { return service.state(context); },
    enabled(value) { enabled = value; }, response(value) { response = value; },
    hold(value) { gate = value; }, holdCheck(value) { checkGate = value; }, holdFlush(value) { flushGate = value; },
    failStorage(value = true) { failStorage = value; }, counts() { return { calls, opens, badges, checks }; } };
}

test('启动、恢复前台和读取授权摘要都不发起通知申请', async () => {
  const f = fixture();
  f.enterForeground();
  assert.equal(await f.state(), 'unrequested');
  f.service.stop();
  f.enterForeground();
  assert.equal(await f.state(), 'unrequested');
  assert.equal(f.counts().calls, 0);
  assert.equal(f.values.has('notificationPromptHandled'), false);
});

test('首次点击设置入口先持久化标记，允许后刷新角标', async () => {
  const f = fixture();
  f.enterForeground();
  await f.manage();
  assert.equal(await f.state(), 'enabled');
  assert.equal(f.values.get('notificationPromptHandled'), true);
  assert.equal(f.counts().calls, 1);
  assert.equal(f.counts().badges, 1);
});

test('拒绝后重启仍显示关闭，再点设置入口打开系统设置', async () => {
  const f = fixture();
  f.response('deny');
  f.enterForeground();
  await f.manage();
  assert.equal(await f.state(), 'disabled');
  assert.equal(f.counts().badges, 0);
  const restarted = fixture(f.values);
  restarted.enterForeground();
  assert.equal(restarted.counts().calls, 0);
  await restarted.manage();
  assert.equal(restarted.counts().opens, 1);
  assert.equal(restarted.counts().calls, 0);
});

test('系统已经开启通知时从设置进入系统管理', async () => {
  const f = fixture();
  f.enabled(true);
  f.enterForeground();
  assert.equal(await f.state(), 'enabled');
  await f.manage();
  assert.equal(f.counts().opens, 1);
  assert.equal(f.counts().calls, 0);
});

test('技术失败撤回首次标记，下一次点击可以重试', async () => {
  const f = fixture();
  f.enterForeground();
  f.response('error');
  await assert.rejects(f.manage(), /1600003/);
  assert.equal(await f.state(), 'unrequested');
  f.response('allow');
  await f.manage();
  assert.equal(f.counts().calls, 2);
  assert.equal(f.counts().badges, 1);
});

test('本地标记保存失败不能发起系统弹窗', async () => {
  const f = fixture();
  f.enterForeground();
  f.failStorage();
  await assert.rejects(f.manage(), /保存失败/);
  assert.equal(f.counts().calls, 0);
  assert.equal(await f.state(), 'unrequested');
  f.failStorage(false);
  await f.manage();
  assert.equal(f.counts().calls, 1);
});

test('读取状态期间退到后台，恢复后仍需用户再次点击', async () => {
  const f = fixture(), gate = deferred();
  f.enterForeground();
  f.holdCheck(gate);
  const running = f.manage();
  await tick();
  f.service.stop();
  gate.resolve();
  await running;
  assert.equal(f.counts().calls, 0);
  assert.equal(f.values.has('notificationPromptHandled'), false);
  await f.manage();
  assert.equal(f.counts().opens, 0);
  f.enterForeground();
  assert.equal(f.counts().calls, 0);
  await f.manage();
  assert.equal(f.counts().calls, 1);
});

test('标记落盘期间退到后台会撤回标记', async () => {
  const f = fixture(), gate = deferred();
  f.enterForeground();
  f.holdFlush(gate);
  const running = f.manage();
  await tick();
  f.service.stop();
  gate.resolve();
  await running;
  assert.equal(f.counts().calls, 0);
  assert.equal(f.values.get('notificationPromptHandled'), false);
  f.enterForeground();
  await f.manage();
  assert.equal(f.counts().calls, 1);
});

test('授权窗口未完成时重复动作不会发起第二次授权请求', async () => {
  const f = fixture(), gate = deferred();
  f.enterForeground();
  f.hold(gate);
  const first = f.manage();
  await tick();
  const second = f.manage();
  await tick();
  assert.equal(f.counts().calls, 1);
  gate.resolve();
  await Promise.all([first, second]);
  assert.equal(f.counts().calls, 1);
});

test('从系统设置返回重新读取权限，已开启时刷新角标', async () => {
  const f = fixture();
  f.enterForeground();
  f.response('deny');
  await f.manage();
  await f.manage();
  assert.equal(f.counts().opens, 1);
  f.enabled(true);
  await f.service.refresh(f.context);
  assert.equal(await f.state(), 'enabled');
  assert.equal(f.counts().badges, 1);
});

test('主窗口就绪后启用设置授权入口，后台及销毁停止受理', async () => {
  const starts = [], stops = [], loads = [];
  const Ability = load('entryability/EntryAbility', {
    '../services/NativeCoreService': { NativeCoreService: { start() {} } },
    '../services/PrivacyPolicyService': { PrivacyPolicyService: { async removeLegacyConsent() {} } },
    '@kit.AbilityKit': { UIAbility: class {} },
    '../services/LegacySyncScheduleService': { LegacySyncScheduleService: { async remove() {} } },
    '../services/BackgroundRepositorySyncService': { BackgroundRepositorySyncService: { async start() {} } },
    '../services/DataSetManager': { DataSetManager: { async flushAll() {} } },
    '../services/RepositorySyncService': { emptyRepositorySyncState() {},
      SyncStartPolicy: { Reuse: 'Reuse' }, RepositorySyncService: { start() {} } },
    '../services/DeviceBadgeService': { DeviceBadgeService: { start() {}, stop() {}, close() {} } },
    '../services/NotificationManager': { NotificationManager: { async start() {}, resume() {}, stop() {}, hasMissingRepository() { return false; } } },
    '../services/HttpApiService': { HttpApiService: { attachWindow() {}, async start() {}, async stop() {} } },
    '../services/NotificationPermissionService': { NotificationPermissionService: {
      enterForeground() { starts.push(true); }, stop() { stops.push(true); }
    } },
    '../ui/Theme': { UiColor: {} }
  }, { LocalStorage: class {} }).default;
  const ability = new Ability(); ability.context = {};
  const stage = { async getMainWindow() { return { async setWindowSystemBarProperties() {} }; },
    loadContent(page, storage, done) { loads.push(done); } };
  ability.onForeground(); assert.equal(starts.length, 0);
  await ability.onWindowStageCreate(stage); assert.equal(starts.length, 0);
  ability.onBackground(); loads[0]({ code: 0 }); assert.equal(starts.length, 0);
  ability.onForeground(); assert.deepEqual(starts, [true]);
  ability.onDestroy(); assert.equal(stops.length, 2);
});

function settingsFixture() {
  const filename = path.resolve('entry/src/main/ets/pages/Settings.ets');
  const source = fs.readFileSync(filename, 'utf8').split('  @Builder')[0]
    .replace(/@Entry\n|@Component\n|@State /g, '')
    .replace('struct Settings', 'export class Settings') + '}';
  const timers = new Map();
  let state = 'enabled', refreshed = 0, reads = 0, readGate, nextId = 1, foreground = true;
  let calendarState = 'disabled', calendarManaged = 0;
  let managed = 0, manageError, manageGate, reminderRefreshes = 0, reminderGate, summary = '已安排 1 次提醒';
  const Settings = load('pages/Settings', {
    'liborg_tasks_harmony.so': { Workspace: class {} },
    '../ui/TaskStatePresentation': { TaskStateCategory: { Todo: 'Todo', Doing: 'Doing', Wait: 'Wait', Done: 'Done', Cancel: 'Cancel' } },
    '../models/OrgTask': { DEFAULT_CONFIG: {} },
    '../services/CalendarPermissionService': {CalendarPermissionService:{async state(){return calendarState},async manage(){calendarManaged++;calendarState='enabled'},async request(){calendarState='enabled';return true}}},
    '../services/ReminderManager': { ReminderManager: {
      configuration:async()=>({enabled:false,eventDurationMinutes:5}), permissionState:async()=>calendarState, managePermission:async()=>{calendarManaged++;calendarState='enabled'},
      subscribe: () => () => {}, summary: () => summary, async refresh() { reminderRefreshes++; if (reminderGate) await reminderGate.promise; }
    } },
    '../services/AppConfigService': {},
    '../services/AppLanguage': { async loadAppLanguage() { return 'default'; } },
    '../services/NotebookService': {},
    '../services/NativeCoreService': { coreErrorMessage: error => error.message },
    '../ui/Theme': {}, '../services/FileTargetService': {},
    '../services/NotificationManager': { NotificationManager: { async start() {}, resume() {}, stop() {}, hasMissingRepository() { return false; } } },
    '../services/HttpApiService': { HttpApiService: { attachWindow() {}, async start() {}, async stop() {} } },
    '../services/NotificationPermissionService': { NotificationPermissionService: {
      isForeground() { return foreground; },
      async state() { reads++; const result = state, gate = readGate; readGate = undefined; if (gate) await gate.promise; return result; },
      async refresh() { refreshed++; return state; },
      async manage() { managed++; if (manageGate) await manageGate.promise; if (manageError) throw manageError; }
    } }
  }, { source, setTimeout(callback, delay) { assert.equal(delay, 1000); const id = nextId++; timers.set(id, callback); return id; },
    clearTimeout(id) { timers.delete(id); } }).Settings;
  const settings = new Settings();
  settings.load = async () => {};
  settings.getUIContext = () => ({ getHostContext: () => ({}) });
  return { settings, timers, calendar(value){calendarState=value}, calendarManaged:()=>calendarManaged, state(value) { state = value; }, refreshed: () => refreshed, reads: () => reads,
    foreground(value) { foreground = value; }, holdRead(gate) { readGate = gate; },
    managed: () => managed, failManage(error) { manageError = error; }, holdManage(gate) { manageGate = gate; },
    reminderRefreshes: () => reminderRefreshes, holdReminder(gate) { reminderGate = gate; }, summary(value) { summary = value; },
    async advance() { const [id, callback] = timers.entries().next().value; timers.delete(id); await callback(); } };
}

test('半屏系统设置改变权限后定期重读状态，仅重新开启时重算角标', async () => {
  const f = settingsFixture(); f.settings.section = '应用程序'; f.settings.onPageShow(); await tick();
  assert.equal(f.settings.notificationState, 'enabled'); assert.equal(f.timers.size, 1);
  f.state('disabled'); await f.advance();
  assert.equal(f.settings.notificationState, 'disabled'); assert.equal(f.refreshed(), 0);
  f.state('enabled'); await f.advance(); assert.equal(f.settings.notificationState, 'enabled');
  assert.equal(f.refreshed(), 1); await f.advance(); assert.equal(f.refreshed(), 1);
  f.settings.onPageHide(); assert.equal(f.timers.size, 0);
});

test('页面隐藏时停止定时检查，旧读取不覆盖重新显示后的状态', async () => {
  const f = settingsFixture(), read = deferred();
  f.holdRead(read); f.settings.onPageShow(); await tick();
  f.settings.onPageHide(); assert.equal(f.timers.size, 0);
  f.state('disabled'); f.settings.onPageShow(); await tick();
  assert.equal(f.settings.notificationState, 'disabled'); assert.equal(f.timers.size, 1);
  read.resolve(); await tick(); assert.equal(f.settings.notificationState, 'disabled');
  f.settings.aboutToDisappear(); assert.equal(f.timers.size, 0);
});

test('其他设置分组与应用后台不定期读取权限', async () => {
  const f = settingsFixture(); f.settings.section = '文件入口'; f.settings.onPageShow(); await tick();
  const before = f.reads(); await f.advance(); assert.equal(f.reads(), before);
  f.settings.section = '应用程序'; f.foreground(false); await f.advance(); assert.equal(f.reads(), before);
  f.foreground(true); await f.advance(); assert.equal(f.reads(), before + 1);
  f.settings.onPageHide();
});

test('设置首页显示通知摘要，保持前台权限更新', async () => {
  const f = settingsFixture(); f.settings.onPageShow(); await tick();
  const before = f.reads(); f.state('disabled'); await f.advance();
  assert.equal(f.reads(), before + 1); assert.equal(f.settings.notificationState, 'disabled');
  f.foreground(false); await f.advance(); assert.equal(f.reads(), before + 1);
  f.settings.onPageHide();
});

test('日历授权摘要区分允许、未授权与读取失败', () => {
  const f = settingsFixture(); f.settings.calendarState = 'enabled'; assert.match(f.settings.calendarDetail(), /已允许/);
  f.settings.calendarState = 'disabled'; assert.match(f.settings.calendarDetail(), /点击授权/);
  f.settings.calendarState = 'error'; assert.match(f.settings.calendarDetail(), /重试/);
});

test('应用自身通知设置只刷新授权与角标，不额外触发日历同步', async () => {
  const f = settingsFixture(); f.settings.notificationState = 'enabled'; await f.settings.manageNotifications();
  assert.equal(f.managed(), 1); assert.equal(f.reminderRefreshes(), 0);
});

test('通知系统设置失败可重试，重复点击不会打开多个窗口', async () => {
  const f = settingsFixture(), gate = deferred(); f.settings.notificationState = 'disabled'; f.holdManage(gate);
  const first = f.settings.manageNotifications(); await tick(); await f.settings.manageNotifications();
  assert.equal(f.managed(), 1); gate.resolve(); await first;
  f.failManage(new Error('系统设置打开失败')); await f.settings.manageNotifications();
  assert.match(f.settings.message, /系统设置打开失败/); assert.equal(f.settings.notificationBusy, false);
});

test('日历授权恢复后自动刷新事件管理器，不提供额外同步入口', async () => {
  const f = settingsFixture(); f.settings.section = '任务提醒'; f.settings.onPageShow(); await tick();
  f.calendar('enabled'); await f.advance(); assert.equal(f.reminderRefreshes(), 1);
  await f.advance(); assert.equal(f.reminderRefreshes(), 1); f.settings.onPageHide();
});

test('日历授权操作防止重复进入，恢复后自动维护事件', async () => {
  const f = settingsFixture(); f.settings.notificationVisible = true; f.settings.calendarState = 'disabled';
  const pending = f.settings.manageCalendar(); await f.settings.manageCalendar(); await pending;
  assert.equal(f.calendarManaged(), 1); assert.equal(f.settings.calendarState, 'enabled');
  assert.equal(f.reminderRefreshes(), 1); assert.equal(f.settings.calendarBusy, false);
});

test('日历状态读取失败时重读，不重复打开授权窗口', async () => {
  const f = settingsFixture(); f.settings.notificationVisible = true; f.settings.calendarState = 'error'; f.calendar('enabled');
  await f.settings.manageCalendar(); assert.equal(f.calendarManaged(), 0); assert.equal(f.settings.calendarState, 'enabled');
});
