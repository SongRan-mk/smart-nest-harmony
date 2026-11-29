import { common } from '@kit.AbilityKit';
import { DefaultDataFactory } from '../model/DefaultDataFactory';
import { ActuatorDevice, BaseDevice, SensorDevice } from '../model/DeviceModels';
import {
  AutomationRule,
  ConditionOperator,
  DeviceKind,
  EnvironmentSnapshot,
  ExecutionLog,
  formatTimestamp,
  LogicOperator,
  LogSource,
  MetricKey,
  PersistedAppState,
  RoomId,
  RoomInfo,
  RulePriority,
  ScenePreset,
  SerializedDeviceState,
  SimConfig
} from '../model/Types';
import { PersistenceService } from './PersistenceService';
import {
  EngineCycleSummary,
  RuleEngine,
  RuleEvalResult,
  RuleValidationResult
} from './RuleEngine';
import { SimulationEngine } from './SimulationEngine';

export interface MockDiagItem {
  category: string;
  name: string;
  inputDesc: string;
  expectedDesc: string;
  actualDesc: string;
  passed: boolean;
}

export interface MockDiagReport {
  runAtText: string;
  passedCount: number;
  totalCount: number;
  items: MockDiagItem[];
}

export type ResidentRoom = 'living' | 'study' | 'bedroom' | 'balcony' | 'outside';
export type ResidentPose = 'sitting_sofa' | 'sitting_desk' | 'sleeping_bed' | 'standing' | 'smoke_alert' | 'away';

export interface ResidentCommand {
  room: ResidentRoom;
  pose: ResidentPose;
  seq: number;
}

export interface DayWeatherSlot {
  temp: number;
  humi: number;
  lux: number;
  smoke: number;
}

export interface DailyWeatherPlan {
  profileIndex: number;
  profileName: string;
  s1: DayWeatherSlot;
  s2: DayWeatherSlot;
  s3: DayWeatherSlot;
  s4: DayWeatherSlot;
  s5: DayWeatherSlot;
  s6: DayWeatherSlot;
}

export interface DayTheaterStatus {
  running: boolean;
  completed: boolean;
  mitigating: boolean;
  stageIndex: number;
  totalStages: number;
  stageTag: string;
  weatherName: string;
  butlerHeadline: string;
  butlerNarration: string;
}

export const STORE_REVISION_KEY: string = 'storeRevision';

/**
 * 智巢中枢全局响应式状态协调中心
 * 连接模型层、规则/仿真引擎、持久化层与 ArkUI 视图层
 */
export class SmartHomeStore {
  private static instance: SmartHomeStore | undefined = undefined;
  private static readonly MAX_LOGS: number = 80;

  private readonly persistence: PersistenceService = new PersistenceService();
  private readonly rooms: RoomInfo[] = DefaultDataFactory.createRooms();
  private readonly scenes: ScenePreset[] = DefaultDataFactory.createDefaultScenes();

  private devices: BaseDevice[] = [];
  private rules: AutomationRule[] = [];
  private logs: ExecutionLog[] = [];
  private simConfig: SimConfig = DefaultDataFactory.createDefaultSimConfig();
  private activeSceneId: string = '';

  private initialized: boolean = false;
  private restoredFromDisk: boolean = false;
  private revision: number = 0;
  private simTimerId: number = -1;

  private theaterTimerId: number = -1;
  private theaterRunning: boolean = false;
  private theaterCompleted: boolean = false;
  private theaterMitigating: boolean = false;
  private theaterStage: number = 0;
  private theaterClockOverride: string = '';
  private weatherProfileIndex: number = 0;
  private dailyWeatherPlan: DailyWeatherPlan = SmartHomeStore.createWeatherPlan(0);
  private residentRoom: ResidentRoom = 'living';
  private residentPose: ResidentPose = 'sitting_sofa';
  private residentCmdSeq: number = 0;
  private butlerHeadline: string = '推门直入大客厅 · 智巢守卫中';
  private butlerNarration: string = '点击地板自由走动，点击沙发/大床/书桌/窗帘直接互动，或点「24h」体验随机气象仿真。';

  private constructor() {
    this.devices = DefaultDataFactory.createDefaultDevices();
    this.rules = DefaultDataFactory.createDefaultRules();
    this.logs = DefaultDataFactory.createInitialLogs();
  }

  public static getInstance(): SmartHomeStore {
    if (!SmartHomeStore.instance) {
      SmartHomeStore.instance = new SmartHomeStore();
    }
    return SmartHomeStore.instance;
  }

  /**
   * 绑定 Ability Context 并从 Preferences 恢复历史状态
   */
  public init(context: common.Context): void {
    if (this.initialized) {
      return;
    }
    AppStorage.setOrCreate(STORE_REVISION_KEY, 0);
    this.persistence.init(context);

    const saved = this.persistence.loadSnapshot();
    if (saved) {
      this.applyPersistedState(saved);
      this.restoredFromDisk = true;
      this.appendLog(
        LogSource.SIMULATION,
        '冷启动恢复成功',
        `已从本地持久化恢复 ${this.devices.length} 台设备状态与 ${this.rules.length} 条联动规则`
      );
    } else {
      this.devices = DefaultDataFactory.createDefaultDevices();
      this.rules = DefaultDataFactory.createDefaultRules();
      this.logs = DefaultDataFactory.createInitialLogs();
      this.simConfig = DefaultDataFactory.createDefaultSimConfig();
      this.activeSceneId = '';
      this.restoredFromDisk = false;
      this.persistAsync();
    }

    this.initialized = true;
    if (this.simConfig.autoRunning) {
      this.startTimerLoop();
    }
    this.notifyChanged();
  }

  private applyPersistedState(saved: PersistedAppState): void {
    const freshDevices = DefaultDataFactory.createDefaultDevices();
    for (let i = 0; i < freshDevices.length; i++) {
      const dev = freshDevices[i];
      for (let j = 0; j < saved.devices.length; j++) {
        if (saved.devices[j].id === dev.id) {
          dev.applySerialized(saved.devices[j]);
          break;
        }
      }
    }
    this.devices = freshDevices;
    const defaultRules = DefaultDataFactory.createDefaultRules();
    if (saved.rules.length > 0) {
      // 兼容旧版本持久化缓存：为缺失 priority 的内置规则自动补齐出厂优先级
      for (let i = 0; i < saved.rules.length; i++) {
        if (saved.rules[i].priority === undefined) {
          for (let k = 0; k < defaultRules.length; k++) {
            if (defaultRules[k].id === saved.rules[i].id) {
              saved.rules[i].priority = defaultRules[k].priority;
              break;
            }
          }
          if (saved.rules[i].priority === undefined) {
            saved.rules[i].priority = RulePriority.NORMAL;
          }
        }
      }
      // 自动为旧缓存迁移内置高温规则（补齐有人在位条件，避免无人空开空调）
      for (let i = 0; i < saved.rules.length; i++) {
        if (saved.rules[i].id === 'rule_high_temp_ac' && saved.rules[i].conditions.length === 1) {
          for (let k = 0; k < defaultRules.length; k++) {
            if (defaultRules[k].id === 'rule_high_temp_ac') {
              saved.rules[i].name = defaultRules[k].name;
              saved.rules[i].description = defaultRules[k].description;
              saved.rules[i].conditions = defaultRules[k].conditions;
              break;
            }
          }
        }
      }
      // 自动为旧缓存补入内置自愈恢复规则 rule_smoke_clear_reset
      let hasClearRule = false;
      for (let i = 0; i < saved.rules.length; i++) {
        if (saved.rules[i].id === 'rule_smoke_clear_reset') {
          hasClearRule = true;
          break;
        }
      }
      if (!hasClearRule) {
        for (let k = 0; k < defaultRules.length; k++) {
          if (defaultRules[k].id === 'rule_smoke_clear_reset') {
            saved.rules.push(defaultRules[k]);
            break;
          }
        }
      }
      this.rules = saved.rules;
    } else {
      this.rules = defaultRules;
    }
    this.logs = saved.logs.length > 0 ? saved.logs.slice(0, SmartHomeStore.MAX_LOGS) : DefaultDataFactory.createInitialLogs();
    if (saved.simConfig && saved.simConfig.snapshots.length > 0) {
      this.simConfig = saved.simConfig;
    } else {
      this.simConfig = DefaultDataFactory.createDefaultSimConfig();
    }
    this.activeSceneId = saved.activeSceneId;
    if (!this.isHomeOccupied()) {
      this.residentRoom = 'outside';
      this.residentPose = 'away';
    } else if (this.activeSceneId === 'scene_sleep') {
      this.residentRoom = 'bedroom';
      this.residentPose = 'sleeping_bed';
    } else {
      this.residentRoom = 'living';
      this.residentPose = 'sitting_sofa';
    }
  }

  public getRooms(): RoomInfo[] {
    return this.rooms;
  }

  public getDevices(roomFilter: RoomId = RoomId.ALL): BaseDevice[] {
    if (roomFilter === RoomId.ALL) {
      return this.devices.slice();
    }
    const list: BaseDevice[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      if (this.devices[i].roomId === roomFilter) {
        list.push(this.devices[i]);
      }
    }
    return list;
  }

  public getSensors(): SensorDevice[] {
    const list: SensorDevice[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      const dev = this.devices[i];
      if (dev instanceof SensorDevice) {
        list.push(dev);
      }
    }
    return list;
  }

  public getActuators(): ActuatorDevice[] {
    const list: ActuatorDevice[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      const dev = this.devices[i];
      if (dev instanceof ActuatorDevice) {
        list.push(dev);
      }
    }
    return list;
  }

  public getDeviceById(id: string): BaseDevice | undefined {
    for (let i = 0; i < this.devices.length; i++) {
      if (this.devices[i].id === id) {
        return this.devices[i];
      }
    }
    return undefined;
  }

  public getRules(): AutomationRule[] {
    return this.rules.slice();
  }

  public getRuleById(id: string): AutomationRule | undefined {
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].id === id) {
        return this.rules[i];
      }
    }
    return undefined;
  }

  public getScenes(): ScenePreset[] {
    return this.scenes;
  }

  public getActiveSceneId(): string {
    return this.activeSceneId;
  }

  public getLogs(filter?: LogSource): ExecutionLog[] {
    if (!filter) {
      return this.logs.slice();
    }
    const list: ExecutionLog[] = [];
    for (let i = 0; i < this.logs.length; i++) {
      if (this.logs[i].source === filter) {
        list.push(this.logs[i]);
      }
    }
    return list;
  }

  public getSimConfig(): SimConfig {
    return this.simConfig;
  }

  public getSnapshots(): EnvironmentSnapshot[] {
    return this.simConfig.snapshots.slice();
  }

  public getTotalWatts(): number {
    return SimulationEngine.calculateTotalWatts(this.devices);
  }

  public getOnlineCount(): number {
    let count = 0;
    for (let i = 0; i < this.devices.length; i++) {
      if (this.devices[i].online) {
        count += 1;
      }
    }
    return count;
  }

  public getTotalDeviceCount(): number {
    return this.devices.length;
  }

  public getActiveAlertCount(): number {
    let count = 0;
    for (let i = 0; i < this.devices.length; i++) {
      if (this.devices[i].isAlertActive()) {
        count += 1;
      }
    }
    return count;
  }

  public getPrimaryTempText(): string {
    const dev = this.getDeviceById('sensor_living_temp');
    return dev ? dev.getPrimaryValueText() : '--';
  }

  public getPrimaryHumiText(): string {
    const dev = this.getDeviceById('sensor_living_humi');
    return dev ? dev.getPrimaryValueText() : '--';
  }

  public isRestoredFromDisk(): boolean {
    return this.restoredFromDisk;
  }

  public getPersistenceStatusText(): string {
    if (this.persistence.isMemoryFallback()) {
      return '内存降级模式';
    }
    return this.restoredFromDisk ? '已从本地持久化恢复' : '本地首选项已同步';
  }

  public getCurrentVirtualTimeText(): string {
    if (this.theaterClockOverride.length > 0) {
      return this.theaterClockOverride;
    }
    const virtualHour = (8 + Math.max(0, this.simConfig.tickIndex - 1) * 2) % 24;
    return `${virtualHour.toString().padStart(2, '0')}:00`;
  }

  public getDayTheaterStatus(): DayTheaterStatus {
    const tags: string[] = ['待命', '08:00 晨醒', '10:00 离家', '14:00 午归', '19:00 办公', '21:00 晚间', '22:30 睡眠'];
    const idx = (this.theaterStage >= 0 && this.theaterStage < tags.length) ? this.theaterStage : 0;
    return {
      running: this.theaterRunning,
      completed: this.theaterCompleted,
      mitigating: this.theaterMitigating,
      stageIndex: this.theaterStage,
      totalStages: 6,
      stageTag: tags[idx],
      weatherName: this.dailyWeatherPlan.profileName,
      butlerHeadline: this.butlerHeadline,
      butlerNarration: this.butlerNarration
    };
  }

  public getResidentCommand(): ResidentCommand {
    return {
      room: this.residentRoom,
      pose: this.residentPose,
      seq: this.residentCmdSeq
    };
  }

  private issueResidentCommand(room: ResidentRoom, pose: ResidentPose): void {
    this.residentRoom = room;
    this.residentPose = pose;
    this.residentCmdSeq += 1;
  }

  private static randRange(minVal: number, maxVal: number, decimals: number): number {
    const raw = minVal + Math.random() * (maxVal - minVal);
    const factor = Math.pow(10, decimals);
    return Math.round(raw * factor) / factor;
  }

  private static createWeatherPlan(profileIdx: number): DailyWeatherPlan {
    const idx = ((profileIdx % 3) + 3) % 3;
    if (idx === 1) {
      // 多云凉爽日：午后 <= 28℃ 不开空调，晚间烟雾平稳，验证引擎并非写死固定动作
      return {
        profileIndex: 1,
        profileName: '多云凉爽 · 平稳安宁',
        s1: { temp: SmartHomeStore.randRange(21.6, 23.4, 1), humi: 58, lux: Math.round(SmartHomeStore.randRange(320, 460, 0)), smoke: Math.round(SmartHomeStore.randRange(12, 18, 0)) },
        s2: { temp: SmartHomeStore.randRange(24.0, 26.2, 1), humi: 55, lux: Math.round(SmartHomeStore.randRange(320, 440, 0)), smoke: Math.round(SmartHomeStore.randRange(12, 18, 0)) },
        s3: { temp: SmartHomeStore.randRange(25.2, 27.4, 1), humi: 52, lux: Math.round(SmartHomeStore.randRange(360, 520, 0)), smoke: Math.round(SmartHomeStore.randRange(14, 20, 0)) },
        s4: { temp: SmartHomeStore.randRange(23.8, 25.6, 1), humi: 56, lux: Math.round(SmartHomeStore.randRange(46, 92, 0)), smoke: Math.round(SmartHomeStore.randRange(14, 22, 0)) },
        s5: { temp: SmartHomeStore.randRange(24.2, 26.4, 1), humi: 58, lux: Math.round(SmartHomeStore.randRange(30, 62, 0)), smoke: Math.round(SmartHomeStore.randRange(15, 26, 0)) },
        s6: { temp: SmartHomeStore.randRange(22.8, 24.4, 1), humi: 58, lux: Math.round(SmartHomeStore.randRange(15, 32, 0)), smoke: Math.round(SmartHomeStore.randRange(12, 18, 0)) }
      };
    }
    if (idx === 2) {
      // 阴天闷热日：离家高温节能 + 午归制冷 + 晚间烟雾并发仲裁
      return {
        profileIndex: 2,
        profileName: '阴天闷热 · 晚间险情',
        s1: { temp: SmartHomeStore.randRange(22.8, 24.4, 1), humi: 64, lux: Math.round(SmartHomeStore.randRange(210, 290, 0)), smoke: Math.round(SmartHomeStore.randRange(13, 20, 0)) },
        s2: { temp: SmartHomeStore.randRange(28.4, 30.2, 1), humi: 60, lux: Math.round(SmartHomeStore.randRange(240, 340, 0)), smoke: Math.round(SmartHomeStore.randRange(14, 20, 0)) },
        s3: { temp: SmartHomeStore.randRange(29.0, 31.4, 1), humi: 58, lux: Math.round(SmartHomeStore.randRange(260, 380, 0)), smoke: Math.round(SmartHomeStore.randRange(15, 22, 0)) },
        s4: { temp: SmartHomeStore.randRange(25.2, 26.8, 1), humi: 60, lux: Math.round(SmartHomeStore.randRange(40, 78, 0)), smoke: Math.round(SmartHomeStore.randRange(15, 22, 0)) },
        s5: { temp: SmartHomeStore.randRange(29.2, 30.8, 1), humi: 56, lux: Math.round(SmartHomeStore.randRange(26, 55, 0)), smoke: Math.round(SmartHomeStore.randRange(142, 178, 0)) },
        s6: { temp: SmartHomeStore.randRange(24.0, 25.4, 1), humi: 56, lux: Math.round(SmartHomeStore.randRange(14, 30, 0)), smoke: Math.round(SmartHomeStore.randRange(12, 18, 0)) }
      };
    }
    // 默认 0：晴热午后 · 晚间炊烟（完整覆盖高温有人制冷 + 暗光照明 + 烟雾并发冲突仲裁 + 熄灯安睡）
    return {
      profileIndex: 0,
      profileName: '晴热午后 · 晚间炊烟',
      s1: { temp: SmartHomeStore.randRange(23.4, 25.2, 1), humi: 54, lux: Math.round(SmartHomeStore.randRange(460, 640, 0)), smoke: Math.round(SmartHomeStore.randRange(12, 19, 0)) },
      s2: { temp: SmartHomeStore.randRange(26.2, 29.2, 1), humi: 50, lux: Math.round(SmartHomeStore.randRange(420, 580, 0)), smoke: Math.round(SmartHomeStore.randRange(12, 18, 0)) },
      s3: { temp: SmartHomeStore.randRange(30.2, 32.8, 1), humi: 46, lux: Math.round(SmartHomeStore.randRange(580, 760, 0)), smoke: Math.round(SmartHomeStore.randRange(14, 22, 0)) },
      s4: { temp: SmartHomeStore.randRange(24.8, 26.6, 1), humi: 52, lux: Math.round(SmartHomeStore.randRange(45, 86, 0)), smoke: Math.round(SmartHomeStore.randRange(14, 22, 0)) },
      s5: { temp: SmartHomeStore.randRange(29.8, 31.6, 1), humi: 48, lux: Math.round(SmartHomeStore.randRange(28, 58, 0)), smoke: Math.round(SmartHomeStore.randRange(158, 196, 0)) },
      s6: { temp: SmartHomeStore.randRange(24.2, 25.6, 1), humi: 54, lux: Math.round(SmartHomeStore.randRange(14, 30, 0)), smoke: Math.round(SmartHomeStore.randRange(12, 18, 0)) }
    };
  }

  /**
   * 🎲 随机换一天气象数据（支持顺序轮换或纯随机），并按当前剧场幕重新通过规则引擎演算
   */
  public rerollTheaterWeather(cycleNext: boolean = true): DayTheaterStatus {
    if (cycleNext) {
      this.weatherProfileIndex = (this.weatherProfileIndex + 1) % 3;
    } else {
      this.weatherProfileIndex = Math.floor(Math.random() * 3);
    }
    this.dailyWeatherPlan = SmartHomeStore.createWeatherPlan(this.weatherProfileIndex);
    this.appendLog(LogSource.SIMULATION, '切换随机气象日签', `已生成【${this.dailyWeatherPlan.profileName}】全天动态传感曲线`);
    if (this.theaterStage >= 1 && this.theaterStage <= 6) {
      this.executeTheaterStage(this.theaterStage);
    } else {
      this.notifyChanged();
      this.persistAsync();
    }
    return this.getDayTheaterStatus();
  }

  public setWeatherProfileForTest(profileIndex: number): void {
    this.weatherProfileIndex = ((profileIndex % 3) + 3) % 3;
    this.dailyWeatherPlan = SmartHomeStore.createWeatherPlan(this.weatherProfileIndex);
  }

  /**
   * 3D 沙盘直接点控落地窗/电动窗帘（拉合 85% ↔ 闭合 0%）
   */
  public toggleCurtainDirect(): string {
    const curtain = this.getDeviceById('act_living_curtain');
    if (!(curtain instanceof ActuatorDevice)) {
      return '未找到电动窗帘';
    }
    if (!curtain.online) {
      this.appendLog(LogSource.ERROR, '操作拦截 · 客厅电动窗帘', '窗帘当前离线，拒绝开关');
      this.notifyChanged();
      return '电动窗帘离线，操作已拦截';
    }
    if (curtain.powerOn && curtain.levelValue > 15) {
      curtain.setPower(false);
      curtain.setLevel(0);
      curtain.setMode('遮光闭合');
    } else {
      curtain.setPower(true);
      curtain.setLevel(85);
      curtain.setMode('采光拉开');
    }
    this.activeSceneId = '';
    this.appendLog(LogSource.MANUAL, '沙盘直控 · 电动窗帘', `窗帘已切换为【${curtain.getSummaryText()}】`);
    this.notifyChanged();
    this.persistAsync();
    return `电动窗帘：${curtain.getSummaryText()}`;
  }

  /**
   * 离家无人状态下点击 3D 屋内：人物推门进客厅、玄关换鞋并同步红外为【有人】，立刻运行规则引擎（如暗光自动亮灯）
   */
  public notifyResidentEnteredHome(roomLabel: string): string {
    const motion = this.getDeviceById('sensor_bedroom_motion');
    const wasAway = !this.isHomeOccupied();
    if (motion instanceof SensorDevice && motion.online && motion.value < 1) {
      motion.updateReading(1);
    }
    if (this.activeSceneId === 'scene_away') {
      this.activeSceneId = 'scene_home';
    }
    const now = Date.now();
    const summary = RuleEngine.runCycle(this.rules, this.devices, now, true);
    this.ingestCycleLogs(summary);
    if (wasAway) {
      const tip = summary.triggeredCount > 0
        ? `住户推门归家前往${roomLabel}，红外转【有人】并触发 ${summary.triggeredCount} 条规则`
        : `住户推门归家前往${roomLabel}，人体红外已同步为【有人】`;
      this.butlerHeadline = '👟 推门归家 · 玄关换鞋入厅';
      this.butlerNarration = tip;
      this.appendLog(LogSource.SIMULATION, '沙盘互动 · 推门归家', tip);
      this.recordLiveSnapshot(formatTimestamp(now));
      this.notifyChanged();
      this.persistAsync();
      return tip;
    }
    this.notifyChanged();
    return `正走往${roomLabel}`;
  }

  /**
   * 夜间点击主卧大床躺平盖被后，自动熄灭全屋照明进入静音安睡
   */
  public completeSleepAutoLightsOff(): string {
    const livingLight = this.getDeviceById('act_living_light');
    const bedLight = this.getDeviceById('act_bedroom_light');
    const studyLamp = this.getDeviceById('act_study_lamp');
    const purifier = this.getDeviceById('act_bedroom_purifier');
    if (livingLight instanceof ActuatorDevice && livingLight.online) { livingLight.setPower(false); }
    if (bedLight instanceof ActuatorDevice && bedLight.online) { bedLight.setPower(false); }
    if (studyLamp instanceof ActuatorDevice && studyLamp.online) { studyLamp.setPower(false); }
    if (purifier instanceof ActuatorDevice && purifier.online) {
      purifier.setPower(true);
      purifier.setLevel(30);
      purifier.setMode('睡眠静音');
    }
    this.activeSceneId = 'scene_sleep';
    this.butlerHeadline = '🌙 已躺平盖被入睡 · 全屋自动熄灯';
    this.butlerNarration = '客厅、书房与主卧灯光均已熄灭，净化器转入 30% 睡眠静音守夜。';
    this.appendLog(LogSource.SCENE, '入眠自动熄灯', this.butlerNarration);
    this.notifyChanged();
    this.persistAsync();
    return '已盖被入睡，全屋灯光自动熄灭';
  }

  public isHomeOccupied(): boolean {
    const motion = this.getDeviceById('sensor_bedroom_motion');
    if (motion instanceof SensorDevice && motion.online) {
      return motion.value >= 1;
    }
    return false;
  }

  /**
   * 切换执行器开关
   */
  public toggleActuatorPower(deviceId: string): boolean {
    const dev = this.getDeviceById(deviceId);
    if (!(dev instanceof ActuatorDevice)) {
      return false;
    }
    if (!dev.online) {
      this.appendLog(LogSource.ERROR, `操作拦截 · ${dev.name}`, '设备当前处于离线状态，无法切换开关');
      this.notifyChanged();
      this.persistAsync();
      return false;
    }
    const nextPower = !dev.powerOn;
    dev.setPower(nextPower);
    this.activeSceneId = '';
    this.appendLog(LogSource.MANUAL, `手动控制 · ${dev.name}`, `${dev.name}已切换为【${dev.getSummaryText()}】`);
    this.notifyChanged();
    this.persistAsync();
    return true;
  }

  /**
   * 调节执行器数值参数（温度/亮度/窗帘开合度等）
   */
  public setActuatorLevel(deviceId: string, level: number): boolean {
    const dev = this.getDeviceById(deviceId);
    if (!(dev instanceof ActuatorDevice)) {
      return false;
    }
    if (!dev.online) {
      this.appendLog(LogSource.ERROR, `调参拦截 · ${dev.name}`, '设备当前处于离线状态，拒绝调节参数');
      this.notifyChanged();
      this.persistAsync();
      return false;
    }
    if (!dev.setLevel(level)) {
      return false;
    }
    this.appendLog(LogSource.MANUAL, `参数调节 · ${dev.name}`, `设定值更新为 ${dev.levelValue}${dev.unit}`);
    this.notifyChanged();
    this.persistAsync();
    return true;
  }

  /**
   * 切换执行器运行模式（如制冷/除湿/暖白/静音）
   */
  public setActuatorMode(deviceId: string, modeText: string): boolean {
    const dev = this.getDeviceById(deviceId);
    if (!(dev instanceof ActuatorDevice)) {
      return false;
    }
    if (!dev.online) {
      this.appendLog(LogSource.ERROR, `模式切换拦截 · ${dev.name}`, '设备当前处于离线状态，拒绝切换运行模式');
      this.notifyChanged();
      this.persistAsync();
      return false;
    }
    dev.setMode(modeText);
    this.appendLog(LogSource.MANUAL, `模式切换 · ${dev.name}`, `运行模式已切换为【${dev.modeText}】`);
    this.notifyChanged();
    this.persistAsync();
    return true;
  }

  /**
   * 一键应急解除告警：关闭鸣笛报警并将异常烟雾/极端高温复位至安全水平
   */
  public dismissAllAlerts(): string {
    const siren = this.getDeviceById('act_balcony_siren');
    if (siren instanceof ActuatorDevice && siren.online) {
      siren.setPower(false);
      siren.setMode('待机警戒');
    }
    const smoke = this.getDeviceById('sensor_balcony_smoke');
    if (smoke instanceof SensorDevice && smoke.online && smoke.value >= smoke.alertThreshold) {
      smoke.updateReading(18);
    }
    const temp = this.getDeviceById('sensor_living_temp');
    if (temp instanceof SensorDevice && temp.online && temp.value >= temp.alertThreshold) {
      temp.updateReading(25.5);
    }
    const purifier = this.getDeviceById('act_bedroom_purifier');
    if (purifier instanceof ActuatorDevice && purifier.online) {
      purifier.setLevel(45);
      purifier.setMode('静音除味');
    }
    this.activeSceneId = 'scene_reset';
    if (this.theaterStage === 5) {
      this.butlerHeadline = '智巢管家 · 全屋险情已圆满解除';
      this.butlerNarration = '声光报警已关闭，烟雾与室温恢复安全区间，智巢一天沉浸式演播圆满结束！';
    }
    this.appendLog(LogSource.SCENE, '应急解除告警', '已关闭声光报警器并将异常环境数值恢复至安全区间');
    this.recordLiveSnapshot(formatTimestamp(Date.now()));
    this.notifyChanged();
    this.persistAsync();
    return '全部告警已安全解除，环境恢复正常';
  }

  /**
   * 模拟设备上线/离线故障切换
   */
  public toggleDeviceOnline(deviceId: string): boolean {
    const dev = this.getDeviceById(deviceId);
    if (!dev) {
      return false;
    }
    dev.setOnline(!dev.online);
    this.appendLog(
      dev.online ? LogSource.MANUAL : LogSource.ERROR,
      `设备状态变更 · ${dev.name}`,
      dev.online ? `${dev.name}已恢复在线` : `${dev.name}已设为离线故障状态（联动与控制将被安全拦截）`
    );
    this.notifyChanged();
    this.persistAsync();
    return true;
  }

  /**
   * 手动修改传感器读数并触发规则引擎
   */
  public updateSensorValue(deviceId: string, newValue: number): EngineCycleSummary {
    const dev = this.getDeviceById(deviceId);
    if (dev instanceof SensorDevice) {
      if (!dev.online) {
        this.appendLog(LogSource.ERROR, `传感采集拦截 · ${dev.name}`, '传感器处于离线状态，忽略读数修改');
      } else {
        dev.updateReading(newValue);
        this.appendLog(LogSource.SIMULATION, `环境模拟 · ${dev.name}`, `数值调整为 ${dev.getPrimaryValueText()}`);
      }
    }
    const now = Date.now();
    const summary = RuleEngine.runCycle(this.rules, this.devices, now, false);
    this.ingestCycleLogs(summary);
    this.recordLiveSnapshot(formatTimestamp(now));
    this.notifyChanged();
    this.persistAsync();
    return summary;
  }

  /**
   * 触发一键情景模式
   */
  public applyScene(sceneId: string): string {
    let targetScene: ScenePreset | undefined = undefined;
    for (let i = 0; i < this.scenes.length; i++) {
      if (this.scenes[i].id === sceneId) {
        targetScene = this.scenes[i];
        break;
      }
    }
    if (!targetScene) {
      return '未找到对应场景';
    }
    const results = RuleEngine.executeActions(targetScene.actions, this.devices);
    let okCount = 0;
    let failCount = 0;
    for (let i = 0; i < results.length; i++) {
      if (results[i].success) {
        okCount += 1;
      } else {
        failCount += 1;
      }
    }
    this.activeSceneId = targetScene.id;

    // 同步人员在位传感状态：离家布防设为无人(0)，回家/睡眠设为有人(1)
    let motionHint = '';
    const motionSensor = this.getDeviceById('sensor_bedroom_motion');
    if (motionSensor instanceof SensorDevice) {
      if (targetScene.id === 'scene_away') {
        if (motionSensor.online) {
          motionSensor.updateReading(0);
          motionHint = '，人体红外已置为无人';
        } else {
          motionHint = '（人体红外离线未更新）';
        }
        this.issueResidentCommand('outside', 'away');
      } else if (targetScene.id === 'scene_home') {
        if (motionSensor.online) {
          motionSensor.updateReading(1);
          motionHint = '，人体红外已置为有人';
        } else {
          motionHint = '（人体红外离线未更新）';
        }
        this.issueResidentCommand('living', 'sitting_sofa');
      } else if (targetScene.id === 'scene_sleep') {
        if (motionSensor.online) {
          motionSensor.updateReading(1);
          motionHint = '，人体红外已置为有人';
        } else {
          motionHint = '（人体红外离线未更新）';
        }
        const lightSensor = this.getDeviceById('sensor_living_light');
        if (lightSensor instanceof SensorDevice && lightSensor.online) {
          lightSensor.updateReading(26);
        }
        this.theaterClockOverride = '22:30';
        this.issueResidentCommand('bedroom', 'sleeping_bed');
      }
    }

    this.appendLog(
      LogSource.SCENE,
      `切换场景 · ${targetScene.name}`,
      `成功联动 ${okCount} 台设备${failCount > 0 ? `，${failCount} 台离线跳过` : ''}${motionHint}`
    );
    this.recordLiveSnapshot(formatTimestamp(Date.now()));
    this.notifyChanged();
    this.persistAsync();
    return failCount > 0
      ? `已激活【${targetScene.name}】（${okCount}成功/${failCount}离线跳过）${motionHint}`
      : `已激活【${targetScene.name}】${motionHint}`;
  }

  /**
   * 突发环境演练快捷入口
   */
  public triggerDrill(drillType: 'heatwave' | 'smoke' | 'nightfall'): string {
    if (drillType === 'heatwave') {
      const temp = this.getDeviceById('sensor_living_temp');
      if (temp instanceof SensorDevice) {
        temp.setOnline(true);
        temp.updateReading(31.5);
      }
      const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
      this.ingestCycleLogs(summary);
      this.recordLiveSnapshot('热浪演练');
      this.notifyChanged();
      this.persistAsync();
      if (!this.isHomeOccupied() && summary.triggeredCount === 0) {
        return '已注入 31.5℃ 高温，但当前【离家无人】未浪费电开空调';
      }
      return `已注入 31.5℃ 高温工况，触发 ${summary.triggeredCount} 条规则`;
    }
    if (drillType === 'smoke') {
      const smoke = this.getDeviceById('sensor_balcony_smoke');
      if (smoke instanceof SensorDevice) {
        smoke.setOnline(true);
        smoke.updateReading(185);
      }
      if (this.isHomeOccupied()) {
        this.issueResidentCommand('living', 'smoke_alert');
      }
      const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
      this.ingestCycleLogs(summary);
      this.recordLiveSnapshot('烟雾演练');
      this.notifyChanged();
      this.persistAsync();
      return `已注入 185ppm 烟雾工况，触发 ${summary.triggeredCount} 条规则`;
    }
    const light = this.getDeviceById('sensor_living_light');
    const motion = this.getDeviceById('sensor_bedroom_motion');
    if (light instanceof SensorDevice) {
      light.setOnline(true);
      light.updateReading(65);
    }
    const isAwayMode = this.activeSceneId === 'scene_away';
    if (!isAwayMode && motion instanceof SensorDevice && motion.online) {
      motion.updateReading(1);
    }
    const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
    this.ingestCycleLogs(summary);
    this.recordLiveSnapshot('夜幕演练');
    this.notifyChanged();
    this.persistAsync();
    if (isAwayMode) {
      return `已注入夜幕暗光(65lux)，当前处于离家无人状态，未误开照明`;
    }
    return `已注入暗光有人(65lux)工况，触发 ${summary.triggeredCount} 条规则`;
  }

  public toggleRuleEnabled(ruleId: string): void {
    const rule = this.getRuleById(ruleId);
    if (!rule) {
      return;
    }
    rule.enabled = !rule.enabled;
    this.appendLog(
      LogSource.MANUAL,
      `${rule.enabled ? '启用' : '停用'}规则 · ${rule.name}`,
      rule.enabled ? '规则已加入周期联动扫描' : '规则已暂停自动评估'
    );
    this.notifyChanged();
    this.persistAsync();
  }

  public evaluateSingleRuleNow(ruleId: string): RuleEvalResult | undefined {
    const rule = this.getRuleById(ruleId);
    if (!rule) {
      return undefined;
    }
    const res = RuleEngine.evaluateRule(rule, this.devices, Date.now(), true);
    if (res.triggered) {
      this.appendLog(
        LogSource.RULE,
        `试运行命中 · ${rule.name}`,
        `执行 ${res.actionResults.length} 个动作`,
        rule.id
      );
      this.recordLiveSnapshot(formatTimestamp(Date.now()));
    } else {
      this.appendLog(
        LogSource.SIMULATION,
        `试运行未命中 · ${rule.name}`,
        res.skippedReason.length > 0 ? res.skippedReason : '当前条件未满足',
        rule.id
      );
    }
    this.notifyChanged();
    this.persistAsync();
    return res;
  }

  public saveRule(rule: AutomationRule): RuleValidationResult {
    const check = RuleEngine.validateRule(rule);
    if (!check.valid) {
      return check;
    }
    let replaced = false;
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].id === rule.id) {
        this.rules[i] = rule;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      this.rules.unshift(rule);
    }
    this.appendLog(
      LogSource.MANUAL,
      `${replaced ? '更新' : '新建'}规则 · ${rule.name}`,
      `逻辑 ${rule.logic} · ${rule.conditions.length} 条件 -> ${rule.actions.length} 动作`,
      rule.id
    );
    this.notifyChanged();
    this.persistAsync();
    return check;
  }

  public deleteRule(ruleId: string): void {
    const next: AutomationRule[] = [];
    let removedName = '';
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].id === ruleId) {
        removedName = this.rules[i].name;
      } else {
        next.push(this.rules[i]);
      }
    }
    this.rules = next;
    if (removedName.length > 0) {
      this.appendLog(LogSource.MANUAL, `删除规则 · ${removedName}`, '规则已移除并更新持久化');
    }
    this.notifyChanged();
    this.persistAsync();
  }

  public toggleAutoSimulation(): boolean {
    this.simConfig.autoRunning = !this.simConfig.autoRunning;
    if (this.simConfig.autoRunning) {
      this.stopTheaterTimer();
      this.theaterRunning = false;
      this.theaterClockOverride = '';
      this.startTimerLoop();
      this.appendLog(LogSource.SIMULATION, '开启自动环境仿真', '每 3 秒自动推进昼夜温湿度变化并评估联动规则');
    } else {
      this.stopTimerLoop();
      this.appendLog(LogSource.SIMULATION, '暂停自动环境仿真', '已切换为手动交互控制模式');
    }
    this.notifyChanged();
    this.persistAsync();
    return this.simConfig.autoRunning;
  }

  public stepSimulationOnce(): EngineCycleSummary {
    this.stopTheaterTimer();
    this.theaterRunning = false;
    this.theaterClockOverride = '';
    this.simConfig.tickIndex += 1;
    const stepRes = SimulationEngine.stepEnvironment(this.devices, this.simConfig.tickIndex);
    this.simConfig.snapshots = SimulationEngine.appendSnapshot(this.simConfig.snapshots, stepRes.snapshot);

    const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), false);
    this.ingestCycleLogs(summary);
    this.notifyChanged();
    this.persistAsync();
    return summary;
  }

  /**
   * 启动“24h 智巢一天沉浸剧场”自动演播
   * 每次自动演播都会动态生成随机气象日签；若当前时段存在高温/烟雾/鸣笛告警，暂缓进入下一时段，闭环消警后再推进至 22:30 熄灯入眠！
   */
  public startDayTheater(rerollRandom: boolean = true): DayTheaterStatus {
    this.stopTimerLoop();
    this.simConfig.autoRunning = false;
    this.stopTheaterTimer();

    if (rerollRandom) {
      this.weatherProfileIndex = Math.floor(Math.random() * 3);
      this.dailyWeatherPlan = SmartHomeStore.createWeatherPlan(this.weatherProfileIndex);
    }

    this.theaterStage = 0;
    this.theaterCompleted = false;
    this.theaterMitigating = false;
    this.theaterRunning = true;
    this.executeTheaterStage(1);

    this.theaterTimerId = setInterval(() => {
      this.tickDayTheaterAuto();
    }, 3800);

    return this.getDayTheaterStatus();
  }

  /**
   * 单次自动推进时钟：异常未消除前保持在当前时段执行物理消警，全部恢复安全后再进入下一时段直至 22:30 熄灯安睡完成
   */
  public tickDayTheaterAuto(): DayTheaterStatus {
    if (this.hasPendingTheaterAnomaly()) {
      this.runTheaterAlertMitigation();
      return this.getDayTheaterStatus();
    }

    this.theaterMitigating = false;
    if (this.theaterStage < 6) {
      this.executeTheaterStage(this.theaterStage + 1);
      if (this.theaterStage === 6) {
        this.finishDayTheater();
      }
    } else {
      this.finishDayTheater();
    }
    return this.getDayTheaterStatus();
  }

  /**
   * 判定当前是否仍存在未消除的异常状态（有人时高温红标 >= 28℃、烟雾 > 35ppm、或声光报警仍处于鸣笛态）
   */
  public hasPendingTheaterAnomaly(): boolean {
    if (this.getActiveAlertCount() > 0) {
      return true;
    }
    const temp = this.getDeviceById('sensor_living_temp');
    if (this.isHomeOccupied() && temp instanceof SensorDevice && temp.online && temp.value >= 28.0) {
      return true;
    }
    const smoke = this.getDeviceById('sensor_balcony_smoke');
    if (smoke instanceof SensorDevice && smoke.online && smoke.value > 35) {
      return true;
    }
    return false;
  }

  /**
   * 执行物理消警步进：空调持续制冷降温 + 净化器与全开窗帘持续排烟，并触发规则引擎自动解除警报
   */
  private runTheaterAlertMitigation(): void {
    this.theaterMitigating = true;
    const temp = this.getDeviceById('sensor_living_temp') as SensorDevice | undefined;
    const smoke = this.getDeviceById('sensor_balcony_smoke') as SensorDevice | undefined;
    const ac = this.getDeviceById('act_living_ac') as ActuatorDevice | undefined;
    const purifier = this.getDeviceById('act_bedroom_purifier') as ActuatorDevice | undefined;
    const curtain = this.getDeviceById('act_living_curtain') as ActuatorDevice | undefined;

    if (temp && temp.online && temp.value >= 28.0) {
      const targetTemp = (ac && ac.online && ac.powerOn) ? ac.levelValue : 25.0;
      const drop = (ac && ac.online && ac.powerOn) ? 2.6 : 1.0;
      temp.updateReading(Math.max(targetTemp + 1.8, temp.value - drop));
    }

    if (smoke && smoke.online && smoke.value > 25) {
      const boost = (purifier && purifier.online && purifier.powerOn ? Math.round(purifier.levelValue * 0.6) : 20)
        + (curtain && curtain.online && curtain.powerOn && curtain.levelValue >= 80 ? 22 : 0);
      smoke.updateReading(Math.max(22, smoke.value - Math.max(48, boost)));
    }

    const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
    this.ingestCycleLogs(summary);
    this.recordLiveSnapshot(this.getCurrentVirtualTimeText());

    const curTemp = temp ? temp.value : 25.5;
    const curSmoke = smoke ? smoke.value : 18;
    const stillPending = this.hasPendingTheaterAnomaly();

    if (stillPending) {
      this.butlerHeadline = `🛡️ ${this.getCurrentVirtualTimeText()} 异常处置中（暂缓下一时段）`;
      this.butlerNarration = `联动设备持续作业：室温降至 ${curTemp}℃、烟雾降至 ${curSmoke}ppm（剩余 ${this.getActiveAlertCount()} 项告警）…`;
    } else {
      this.theaterMitigating = false;
      this.butlerHeadline = `✅ ${this.getCurrentVirtualTimeText()} 异常已闭环消除`;
      this.butlerNarration = `室温回落至 ${curTemp}℃、烟雾降至 ${curSmoke}ppm，自愈规则已自动关闭警报，即将推进下一时段！`;
      this.appendLog(LogSource.RULE, `闭环消警完成 · ${this.getCurrentVirtualTimeText()}`, this.butlerNarration);
    }

    this.notifyChanged();
    this.persistAsync();
  }

  private finishDayTheater(): void {
    this.stopTheaterTimer();
    this.theaterRunning = false;
    this.theaterMitigating = false;
    this.theaterCompleted = true;
    this.theaterStage = 6;
    this.theaterClockOverride = '22:30';
    this.activeSceneId = 'scene_sleep';
    this.butlerHeadline = '🌙 22:30 深夜入眠 · 24h 仿真圆满完成';
    this.butlerNarration = `今日【${this.dailyWeatherPlan.profileName}】全部 6 幕场景与异常均已闭环完成，全屋灯光熄灭静音守夜。`;
    this.appendLog(LogSource.SIMULATION, '24h 智巢一天仿真圆满结束', this.butlerNarration);
    this.recordLiveSnapshot('22:30');
    this.notifyChanged();
    this.persistAsync();
  }

  /**
   * 暂停/停止沉浸剧场自动演播
   */
  public stopDayTheater(): DayTheaterStatus {
    this.stopTheaterTimer();
    this.theaterRunning = false;
    this.theaterMitigating = false;
    this.notifyChanged();
    return this.getDayTheaterStatus();
  }

  /**
   * 手动单幕推进“智巢一天剧场”（支持逐幕讲解演示）
   */
  public stepDayTheaterNext(): DayTheaterStatus {
    this.stopTheaterTimer();
    this.theaterRunning = false;
    this.theaterCompleted = false;
    this.theaterMitigating = false;
    const nextStage = this.theaterStage >= 6 ? 1 : (this.theaterStage + 1);
    this.executeTheaterStage(nextStage);
    return this.getDayTheaterStatus();
  }

  /**
   * 点击时间轴任意一幕，直接跳播至指定剧情阶段
   */
  public jumpToTheaterStage(stage: number): DayTheaterStatus {
    this.stopTheaterTimer();
    this.theaterRunning = false;
    this.theaterCompleted = false;
    this.theaterMitigating = false;
    const clamped = Math.max(1, Math.min(6, Math.round(stage)));
    this.executeTheaterStage(clamped);
    return this.getDayTheaterStatus();
  }

  private ensureTheaterDevicesAndRulesReady(): void {
    for (let i = 0; i < this.devices.length; i++) {
      this.devices[i].setOnline(true);
    }
    const coreRuleIds: string[] = [
      'rule_high_temp_ac',
      'rule_dark_motion_light',
      'rule_smoke_emergency',
      'rule_smoke_clear_reset'
    ];
    for (let i = 0; i < this.rules.length; i++) {
      for (let j = 0; j < coreRuleIds.length; j++) {
        if (this.rules[i].id === coreRuleIds[j]) {
          this.rules[i].enabled = true;
        }
      }
    }
  }

  private executeTheaterStage(stage: number): void {
    this.ensureTheaterDevicesAndRulesReady();
    this.theaterStage = stage;

    const temp = this.getDeviceById('sensor_living_temp') as SensorDevice | undefined;
    const humi = this.getDeviceById('sensor_living_humi') as SensorDevice | undefined;
    const light = this.getDeviceById('sensor_living_light') as SensorDevice | undefined;
    const motion = this.getDeviceById('sensor_bedroom_motion') as SensorDevice | undefined;
    const smoke = this.getDeviceById('sensor_balcony_smoke') as SensorDevice | undefined;

    const ac = this.getDeviceById('act_living_ac') as ActuatorDevice | undefined;
    const livingLight = this.getDeviceById('act_living_light') as ActuatorDevice | undefined;
    const curtain = this.getDeviceById('act_living_curtain') as ActuatorDevice | undefined;
    const bedLight = this.getDeviceById('act_bedroom_light') as ActuatorDevice | undefined;
    const purifier = this.getDeviceById('act_bedroom_purifier') as ActuatorDevice | undefined;
    const studyLamp = this.getDeviceById('act_study_lamp') as ActuatorDevice | undefined;
    const lock = this.getDeviceById('act_entry_lock') as ActuatorDevice | undefined;
    const siren = this.getDeviceById('act_balcony_siren') as ActuatorDevice | undefined;

    const plan = this.dailyWeatherPlan;

    if (stage === 1) {
      const slot = plan.s1;
      this.theaterClockOverride = '08:00';
      this.activeSceneId = 'scene_home';
      if (temp) { temp.updateReading(slot.temp); }
      if (humi) { humi.updateReading(slot.humi); }
      if (light) { light.updateReading(slot.lux); }
      if (smoke) { smoke.updateReading(slot.smoke); }
      if (motion) { motion.updateReading(1); }

      if (curtain) { curtain.setPower(true); curtain.setLevel(85); curtain.setMode('晨光采光'); }
      if (livingLight) { livingLight.setPower(false); }
      if (bedLight) { bedLight.setPower(false); }
      if (studyLamp) { studyLamp.setPower(false); }
      if (ac) { ac.setPower(false); }
      if (purifier) { purifier.setPower(true); purifier.setLevel(50); purifier.setMode('清晨换气'); }
      if (siren) { siren.setPower(false); }
      if (lock) { lock.setPower(true); }

      this.issueResidentCommand('living', 'sitting_sofa');
      const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
      this.ingestCycleLogs(summary);
      this.butlerHeadline = `08:00 晨醒 (${slot.temp}℃ · ${slot.lux}lx)`;
      this.butlerNarration = `窗帘拉开 85% 采光，住户起身落座客厅沙发（今日气象：${plan.profileName}）。`;
      this.appendLog(LogSource.SCENE, '智巢剧场 · 08:00 晨醒', this.butlerNarration);
      this.recordLiveSnapshot('08:00');
    } else if (stage === 2) {
      const slot = plan.s2;
      this.theaterClockOverride = '10:00';
      this.activeSceneId = 'scene_away';
      if (motion) { motion.updateReading(0); }
      if (light) { light.updateReading(slot.lux); }
      if (temp) { temp.updateReading(slot.temp); }
      if (humi) { humi.updateReading(slot.humi); }
      if (smoke) { smoke.updateReading(slot.smoke); }
      if (livingLight) { livingLight.setPower(false); }
      if (bedLight) { bedLight.setPower(false); }
      if (studyLamp) { studyLamp.setPower(false); }
      if (ac) { ac.setPower(false); }
      if (curtain) { curtain.setPower(true); curtain.setLevel(35); curtain.setMode('半掩布防'); }
      if (purifier) { purifier.setPower(false); }
      if (lock) { lock.setPower(true); }
      if (siren) { siren.setPower(false); }

      this.issueResidentCommand('outside', 'away');
      const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
      this.ingestCycleLogs(summary);
      const ecoTip = slot.temp > 28
        ? `白天室温达 ${slot.temp}℃(${slot.lux}lx)，但无人离家规则节能未误开空调！`
        : `日间光照 ${slot.lux}lx，全屋布防节能待机，未误开照明与空调。`;
      this.butlerHeadline = `10:00 离家布防 · 白天节能 (${slot.lux}lx)`;
      this.butlerNarration = `住户从客厅玄关出门反锁门锁，红外置为【无人】；${ecoTip}`;
      this.appendLog(LogSource.SCENE, '智巢剧场 · 10:00 离家布防', this.butlerNarration);
      this.recordLiveSnapshot('10:00');
    } else if (stage === 3) {
      const slot = plan.s3;
      this.theaterClockOverride = '14:00';
      this.activeSceneId = 'scene_home';
      if (motion) { motion.updateReading(1); }
      if (temp) { temp.updateReading(slot.temp); }
      if (humi) { humi.updateReading(slot.humi); }
      if (light) { light.updateReading(slot.lux); }
      if (smoke) { smoke.updateReading(slot.smoke); }
      if (ac) { ac.setPower(false); }
      if (purifier) { purifier.setPower(true); purifier.setLevel(50); }

      this.issueResidentCommand('living', 'sitting_sofa');
      const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
      this.ingestCycleLogs(summary);
      if (slot.temp > 28.0) {
        this.butlerHeadline = `14:00 午归热浪 (${slot.temp}℃)`;
        this.butlerNarration = `推门归家【有人】且随机高温 ${slot.temp}℃，规则命中(${summary.triggeredCount}条)：空调 24℃ 强力制冷、窗帘 30% 遮阳！`;
      } else {
        this.butlerHeadline = `14:00 午归舒爽 (${slot.temp}℃)`;
        this.butlerNarration = `今日凉爽(${slot.temp}℃ ≤ 28℃)，规则引擎判定无需启动空调，保持自然通风节能待机。`;
      }
      this.appendLog(LogSource.SIMULATION, '智巢剧场 · 14:00 午归', this.butlerNarration);
      this.recordLiveSnapshot('14:00');
    } else if (stage === 4) {
      const slot = plan.s4;
      this.theaterClockOverride = '19:00';
      this.activeSceneId = 'scene_home';
      if (temp) { temp.updateReading(slot.temp); }
      if (humi) { humi.updateReading(slot.humi); }
      if (ac) { ac.setPower(false); ac.setMode('舒适待机'); }
      if (motion) { motion.updateReading(1); }
      if (light) { light.updateReading(slot.lux); }
      if (smoke) { smoke.updateReading(slot.smoke); }
      if (curtain) { curtain.setPower(true); curtain.setLevel(15); curtain.setMode('晚间遮私'); }

      this.issueResidentCommand('study', 'sitting_desk');
      const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
      this.ingestCycleLogs(summary);
      // 19:00 为傍晚入夜书房办公时段（14:00 午归后仍在室内）：从客厅移步书房开灯办公，主卧熄灯节能
      if (studyLamp) { studyLamp.setPower(true); studyLamp.setLevel(85); studyLamp.setMode('晚间办公'); }
      if (bedLight) { bedLight.setPower(false); }
      this.butlerHeadline = `19:00 入夜办公 (${slot.lux}lx)`;
      this.butlerNarration = `傍晚天色入夜(${slot.lux}lx)，住户从客厅移步左上独立书房办公，暗光联动开启照明(${summary.triggeredCount}条)。`;
      this.appendLog(LogSource.SIMULATION, '智巢剧场 · 19:00 入夜办公', this.butlerNarration);
      this.recordLiveSnapshot('19:00');
    } else if (stage === 5) {
      const slot = plan.s5;
      this.theaterClockOverride = '21:00';
      this.activeSceneId = '';
      if (motion) { motion.updateReading(1); }
      if (temp) { temp.updateReading(slot.temp); }
      if (humi) { humi.updateReading(slot.humi); }
      if (light) { light.updateReading(slot.lux); }
      if (smoke) { smoke.updateReading(slot.smoke); }
      if (studyLamp) { studyLamp.setPower(false); }

      const summary = RuleEngine.runCycle(this.rules, this.devices, Date.now(), true);
      this.ingestCycleLogs(summary);
      if (slot.smoke >= 120) {
        this.issueResidentCommand('living', 'smoke_alert');
        this.butlerHeadline = `🔥 21:00 突发烟雾 ${slot.smoke}ppm · 优先仲裁`;
        this.butlerNarration = `紧急规则优先鸣笛、净化器满载并锁死窗帘 100% 排烟（避让 ${summary.conflictSkippedCount} 项冲突），闭环消警中…`;
      } else {
        this.issueResidentCommand('living', 'sitting_sofa');
        this.butlerHeadline = `21:00 晚间平稳 (${slot.smoke}ppm)`;
        this.butlerNarration = `今晚空气洁净(${slot.smoke}ppm)、室温 ${slot.temp}℃，住户在客厅沙发休闲放松。`;
      }
      this.appendLog(LogSource.SIMULATION, '智巢剧场 · 21:00 晚间工况', this.butlerNarration);
      this.recordLiveSnapshot('21:00');
    } else {
      const slot = plan.s6;
      this.theaterClockOverride = '22:30';
      this.activeSceneId = 'scene_sleep';
      if (motion) { motion.updateReading(1); }
      if (temp) { temp.updateReading(slot.temp); }
      if (humi) { humi.updateReading(slot.humi); }
      if (light) { light.updateReading(slot.lux); }
      if (smoke) { smoke.updateReading(slot.smoke); }
      if (livingLight) { livingLight.setPower(false); }
      if (studyLamp) { studyLamp.setPower(false); }
      if (bedLight) { bedLight.setPower(false); }
      if (ac) { ac.setPower(false); }
      if (siren) { siren.setPower(false); }
      if (curtain) { curtain.setPower(true); curtain.setLevel(5); curtain.setMode('遮光安睡'); }
      if (purifier) { purifier.setPower(true); purifier.setLevel(30); purifier.setMode('睡眠静音'); }
      if (lock) { lock.setPower(true); }

      this.issueResidentCommand('bedroom', 'sleeping_bed');
      this.butlerHeadline = '🌙 22:30 深夜入眠 · 全屋自动熄灯';
      this.butlerNarration = '住户回主卧躺床盖被安睡，客厅/书房/主卧灯光全部自动熄灭，净化器静音守夜。';
      this.appendLog(LogSource.SCENE, '智巢剧场 · 22:30 熄灯入眠', this.butlerNarration);
      this.recordLiveSnapshot('22:30');
    }

    this.notifyChanged();
    this.persistAsync();
  }

  public clearLogs(): void {
    this.logs = [];
    this.appendLog(LogSource.MANUAL, '日志已清空', '历史记录已重置');
    this.notifyChanged();
    this.persistAsync();
  }

  public async resetToFactoryDefaults(): Promise<void> {
    this.stopTimerLoop();
    this.stopTheaterTimer();
    this.theaterRunning = false;
    this.theaterCompleted = false;
    this.theaterMitigating = false;
    this.theaterStage = 0;
    this.theaterClockOverride = '';
    this.weatherProfileIndex = 0;
    this.dailyWeatherPlan = SmartHomeStore.createWeatherPlan(0);
    this.issueResidentCommand('living', 'sitting_sofa');
    this.butlerHeadline = '推门直入大客厅 · 智巢守卫中';
    this.butlerNarration = '点击地板自由走动，点击沙发/大床/书桌/窗帘直接互动，或点「24h」体验随机气象仿真。';
    await this.persistence.clearAll();
    this.devices = DefaultDataFactory.createDefaultDevices();
    this.rules = DefaultDataFactory.createDefaultRules();
    this.logs = DefaultDataFactory.createInitialLogs();
    this.simConfig = DefaultDataFactory.createDefaultSimConfig();
    this.activeSceneId = '';
    this.restoredFromDisk = false;
    this.appendLog(LogSource.SIMULATION, '已恢复出厂默认配置', '设备、规则与仿真曲线已重置并落盘');
    await this.persistence.saveSnapshot(this.buildSnapshotPayload());
    this.notifyChanged();
  }

  /**
   * 内置隔离 Mock 自检套件：覆盖正常、边界、异常三类情况
   * 全程使用独立 Mock 对象，不污染用户当前实时家居状态
   */
  public runBuiltInMockSuite(): MockDiagReport {
    const items: MockDiagItem[] = [];

    // 1. 正常用例：高温 > 28℃ 触发开空调
    const mockTemp1 = new SensorDevice(
      'm_temp', 'Mock温度计', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
      MetricKey.TEMPERATURE, 29.5, '℃', 0, 50, 30
    );
    const mockAc1 = new ActuatorDevice(
      'm_ac', 'Mock空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
      false, 26, 16, 30, '℃', '制冷', 1200
    );
    const normalRule: AutomationRule = {
      id: 'm_rule_1', name: '高温制冷', description: '', enabled: true, logic: LogicOperator.AND,
      conditions: [{ id: 'mc1', deviceId: 'm_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }],
      actions: [{ id: 'ma1', deviceId: 'm_ac', targetPowerOn: true, targetLevel: 24 }],
      cooldownMs: 5000, lastTriggeredAt: 0, triggerCount: 0
    };
    const resNormal = RuleEngine.evaluateRule(normalRule, [mockTemp1, mockAc1], 10000);
    items.push({
      category: '正常',
      name: '高温阈值命中联动',
      inputDesc: '温度=29.5℃, 条件: > 28℃',
      expectedDesc: '触发规则并开启空调至24℃',
      actualDesc: `triggered=${resNormal.triggered}, powerOn=${mockAc1.powerOn}, level=${mockAc1.levelValue}℃`,
      passed: resNormal.triggered && mockAc1.powerOn && mockAc1.levelValue === 24
    });

    // 2. 边界用例：恰好等于阈值 28.0℃ 对 > 28 不触发，以及冷却期内不重复触发
    const mockTemp2 = new SensorDevice(
      'm_temp', 'Mock温度计', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
      MetricKey.TEMPERATURE, 28.0, '℃', 0, 50, 30
    );
    const mockAc2 = new ActuatorDevice(
      'm_ac', 'Mock空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
      false, 26, 16, 30, '℃', '制冷', 1200
    );
    const boundaryRule: AutomationRule = {
      id: 'm_rule_2', name: '严格大于边界', description: '', enabled: true, logic: LogicOperator.AND,
      conditions: [{ id: 'mc2', deviceId: 'm_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }],
      actions: [{ id: 'ma2', deviceId: 'm_ac', targetPowerOn: true, targetLevel: 24 }],
      cooldownMs: 5000, lastTriggeredAt: 0, triggerCount: 0
    };
    const resBoundary = RuleEngine.evaluateRule(boundaryRule, [mockTemp2, mockAc2], 10000);
    items.push({
      category: '边界',
      name: '临界阈值(28.0 == 28)严格判定',
      inputDesc: '温度=28.0℃, 条件: > 28℃',
      expectedDesc: '严格不触发，空调保持关闭',
      actualDesc: `triggered=${resBoundary.triggered}, powerOn=${mockAc2.powerOn}`,
      passed: !resBoundary.triggered && !mockAc2.powerOn
    });

    // 3. 异常用例 A：执行器离线时安全拦截
    const mockTemp3 = new SensorDevice(
      'm_temp', 'Mock温度计', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
      MetricKey.TEMPERATURE, 33.0, '℃', 0, 50, 30
    );
    const mockAcOffline = new ActuatorDevice(
      'm_ac', 'Mock离线空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
      false, 26, 16, 30, '℃', '制冷', 1200
    );
    mockAcOffline.setOnline(false);
    const offlineRule: AutomationRule = {
      id: 'm_rule_3', name: '离线拦截测试', description: '', enabled: true, logic: LogicOperator.AND,
      conditions: [{ id: 'mc3', deviceId: 'm_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }],
      actions: [{ id: 'ma3', deviceId: 'm_ac', targetPowerOn: true, targetLevel: 24 }],
      cooldownMs: 5000, lastTriggeredAt: 0, triggerCount: 0
    };
    const resOffline = RuleEngine.evaluateRule(offlineRule, [mockTemp3, mockAcOffline], 10000);
    items.push({
      category: '异常',
      name: '离线执行器动作安全拦截',
      inputDesc: '温度=33.0℃, 但执行器 online=false',
      expectedDesc: '动作被拦截，triggered=false 且保持关闭',
      actualDesc: `triggered=${resOffline.triggered}, reason=${resOffline.skippedReason}`,
      passed: !resOffline.triggered && !mockAcOffline.powerOn
    });

    // 4. 异常用例 B：损坏持久化 JSON 安全回退
    const corruptedRes = PersistenceService.parseRawSnapshot('{broken_json', '[]', '', '', '');
    items.push({
      category: '异常',
      name: '损坏JSON持久化容错回退',
      inputDesc: 'rawDevices="{broken_json"',
      expectedDesc: '安全返回 undefined 不抛异常崩溃',
      actualDesc: `result=${corruptedRes === undefined ? 'undefined(安全回退)' : 'unexpected'}`,
      passed: corruptedRes === undefined
    });

    // 5. 边界/算法用例：高优先级应急规则与常规规则同周期冲突仲裁
    const mTemp = new SensorDevice(
      'm_temp', 'Mock温度', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
      MetricKey.TEMPERATURE, 31.5, '℃', 0, 55, 30
    );
    const mSmoke = new SensorDevice(
      'm_smoke', 'Mock烟雾', RoomId.BALCONY, DeviceKind.SMOKE_SENSOR,
      MetricKey.SMOKE_LEVEL, 185, 'ppm', 0, 500, 120
    );
    const mCurtain = new ActuatorDevice(
      'm_curtain', 'Mock窗帘', RoomId.LIVING_ROOM, DeviceKind.SMART_CURTAIN,
      true, 60, 0, 100, '%', '开度', 35
    );
    const mAc = new ActuatorDevice(
      'm_ac', 'Mock空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
      false, 26, 16, 30, '℃', '制冷', 1200
    );
    const lowHeatRule: AutomationRule = {
      id: 'm_heat', name: '高温遮阳', description: '', enabled: true, priority: RulePriority.NORMAL,
      logic: LogicOperator.AND,
      conditions: [{ id: 'c_h', deviceId: 'm_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }],
      actions: [
        { id: 'a_ac', deviceId: 'm_ac', targetPowerOn: true, targetLevel: 24 },
        { id: 'a_curt_30', deviceId: 'm_curtain', targetPowerOn: true, targetLevel: 30 }
      ],
      cooldownMs: 0, lastTriggeredAt: 0, triggerCount: 0
    };
    const highSmokeRule: AutomationRule = {
      id: 'm_emerg', name: '烟雾应急通风', description: '', enabled: true, priority: RulePriority.EMERGENCY,
      logic: LogicOperator.OR,
      conditions: [{ id: 'c_s', deviceId: 'm_smoke', metricKey: MetricKey.SMOKE_LEVEL, operator: ConditionOperator.GTE, threshold: 120 }],
      actions: [{ id: 'a_curt_100', deviceId: 'm_curtain', targetPowerOn: true, targetLevel: 100 }],
      cooldownMs: 0, lastTriggeredAt: 0, triggerCount: 0
    };
    const arbSummary = RuleEngine.runCycle([lowHeatRule, highSmokeRule], [mTemp, mSmoke, mCurtain, mAc], 30000);
    items.push({
      category: '边界',
      name: '高优先级冲突仲裁锁定',
      inputDesc: '高温31.5℃(窗帘30%)与烟雾185ppm(窗帘100%)并发',
      expectedDesc: '应急优先锁定窗帘100%，高温窗帘避让且空调仍开24℃',
      actualDesc: `curtain=${mCurtain.levelValue}%, ac=${mAc.powerOn ? mAc.levelValue : 0}℃, skipped=${arbSummary.conflictSkippedCount}`,
      passed: mCurtain.levelValue === 100 && mAc.powerOn && mAc.levelValue === 24 && arbSummary.conflictSkippedCount === 1
    });

    let passedCount = 0;
    for (let i = 0; i < items.length; i++) {
      if (items[i].passed) {
        passedCount += 1;
      }
    }

    const report: MockDiagReport = {
      runAtText: formatTimestamp(Date.now()),
      passedCount: passedCount,
      totalCount: items.length,
      items: items
    };
    this.appendLog(
      LogSource.SIMULATION,
      '执行内置 Mock 自检',
      `通过 ${passedCount}/${items.length} 项（覆盖正常/边界/异常）`
    );
    this.notifyChanged();
    this.persistAsync();
    return report;
  }

  public flushSync(): void {
    if (!this.initialized) {
      return;
    }
    this.persistence.saveSnapshotSync(this.buildSnapshotPayload());
  }

  public stopSimulationTimer(): void {
    this.stopTimerLoop();
    this.stopTheaterTimer();
    this.theaterRunning = false;
  }

  /**
   * 响应 UIAbility onBackground：挂起定时器节省系统资源，保留用户自动仿真意向
   */
  public pauseSimulationForBackground(): void {
    this.stopTimerLoop();
    this.stopTheaterTimer();
    this.theaterRunning = false;
  }

  private stopTheaterTimer(): void {
    if (this.theaterTimerId !== -1) {
      clearInterval(this.theaterTimerId);
      this.theaterTimerId = -1;
    }
  }

  /**
   * 响应 UIAbility onForeground：若自动仿真处于开启状态则恢复周期步进
   */
  public resumeSimulationForForeground(): void {
    if (this.initialized && this.simConfig.autoRunning) {
      this.startTimerLoop();
    }
  }

  private startTimerLoop(): void {
    if (this.simTimerId !== -1) {
      return;
    }
    this.simTimerId = setInterval(() => {
      this.stepSimulationOnce();
    }, 3000);
  }

  private stopTimerLoop(): void {
    if (this.simTimerId !== -1) {
      clearInterval(this.simTimerId);
      this.simTimerId = -1;
    }
  }

  private ingestCycleLogs(summary: EngineCycleSummary): void {
    for (let i = 0; i < summary.generatedLogs.length; i++) {
      this.logs.unshift(summary.generatedLogs[i]);
    }
    if (this.logs.length > SmartHomeStore.MAX_LOGS) {
      this.logs = this.logs.slice(0, SmartHomeStore.MAX_LOGS);
    }
  }

  private recordLiveSnapshot(timeLabel: string): void {
    const shortLabel = timeLabel.length === 8 && timeLabel.charAt(2) === ':' && timeLabel.charAt(5) === ':'
      ? timeLabel.substring(0, 5)
      : timeLabel;
    const snap = SimulationEngine.captureSnapshot(this.devices, shortLabel);
    this.simConfig.snapshots = SimulationEngine.appendSnapshot(this.simConfig.snapshots, snap);
  }

  private appendLog(source: LogSource, title: string, detail: string, ruleId?: string): void {
    const now = Date.now();
    const entry: ExecutionLog = {
      id: `log_${now}_${Math.floor(Math.random() * 10000)}`,
      timestamp: now,
      timeText: formatTimestamp(now),
      source: source,
      title: title,
      detail: detail,
      ruleId: ruleId
    };
    this.logs.unshift(entry);
    if (this.logs.length > SmartHomeStore.MAX_LOGS) {
      this.logs = this.logs.slice(0, SmartHomeStore.MAX_LOGS);
    }
  }

  private buildSnapshotPayload(): PersistedAppState {
    const serializedDevices: SerializedDeviceState[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      serializedDevices.push(this.devices[i].toSerialized());
    }
    return {
      devices: serializedDevices,
      rules: this.rules,
      logs: this.logs,
      simConfig: this.simConfig,
      activeSceneId: this.activeSceneId
    };
  }

  private persistAsync(): void {
    this.persistence.saveSnapshot(this.buildSnapshotPayload());
  }

  private notifyChanged(): void {
    this.revision += 1;
    try {
      AppStorage.setOrCreate(STORE_REVISION_KEY, this.revision);
    } catch (_err) {
      // 单元测试无 ArkUI 运行时环境时安全忽略
    }
  }
}
