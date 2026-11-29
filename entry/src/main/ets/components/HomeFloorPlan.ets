import { ActuatorDevice, BaseDevice, SensorDevice } from '../model/DeviceModels';
import { ResidentPose, ResidentRoom, SmartHomeStore } from '../service/SmartHomeStore';

interface Point2D {
  x: number;
  y: number;
}

interface AcParticle {
  p: number;
  lane: number;
}

interface SmokeParticle {
  p: number;
  dx: number;
  size: number;
}

type SpriteKey = 'idle' | 'walkF1' | 'walkF2' | 'walkB0' | 'walkB1' | 'walkB2' | 'sitSofa' | 'sitDesk' | 'sleepBed' | 'smoke1' | 'smoke2';

// 原始 1200x896 逻辑坐标（渲染与点击经 mapX/mapY 自动精确映射至放大后的 960x960 1:1 舞台）
const CROP_X0: number = 0.105;
const CROP_W: number = 0.840;
const PAD_TOP_PX: number = 56;
const SRC_H_PX: number = 896;
const OUT_H_PX: number = 1008;

const NODE_OUTSIDE: Point2D = { x: 0.785, y: 0.742 };
const NODE_ENTRY_IN: Point2D = { x: 0.688, y: 0.662 };
const NODE_LIVING_HUB: Point2D = { x: 0.618, y: 0.578 };
const NODE_LIVING_UP: Point2D = { x: 0.482, y: 0.488 };
const NODE_SOFA_APP: Point2D = { x: 0.535, y: 0.515 };
const NODE_SOFA_SEAT: Point2D = { x: 0.506, y: 0.448 };
const NODE_DOOR_STUDY: Point2D = { x: 0.395, y: 0.432 };
const NODE_STUDY_FLOOR: Point2D = { x: 0.352, y: 0.368 };
const NODE_DESK_CHAIR: Point2D = { x: 0.312, y: 0.338 };
const NODE_DOOR_BED: Point2D = { x: 0.505, y: 0.625 };
const NODE_BED_SIDE: Point2D = { x: 0.425, y: 0.705 };
const NODE_BED_LIE: Point2D = { x: 0.272, y: 0.598 };
const NODE_BALC_DOOR: Point2D = { x: 0.662, y: 0.455 };
const NODE_BALC_SPOT: Point2D = { x: 0.782, y: 0.425 };
const NODE_SMOKE_CHECK: Point2D = { x: 0.618, y: 0.482 };
const NODE_SAFE_PURIFIER: Point2D = { x: 0.486, y: 0.618 };

/**
 * 响应式悬浮玻璃设备控制微标（独立 @Component + @Prop，确保 ArkUI 状态变更实时刷新）
 */
@Component
struct FloorStatusPill {
  @Prop label: string = '';
  @Prop leftPct: string = '50%';
  @Prop topPct: string = '50%';
  @Prop active: boolean = false;
  @Prop darkAmbient: boolean = false;
  @Prop activeBg: string = '#EB1677FF';
  @Prop activeFg: string = '#FFFFFF';
  onTap: () => void = () => {};

  build() {
    Text(this.label)
      .fontSize(10)
      .fontWeight(FontWeight.Bold)
      .fontColor(this.active ? this.activeFg : (this.darkAmbient ? '#E2E8F0' : '#334155'))
      .backgroundColor(this.active ? this.activeBg : (this.darkAmbient ? '#CC0F172A' : '#E6FFFFFF'))
      .padding({ left: 8, right: 8, top: 3.5, bottom: 3.5 })
      .borderRadius(12)
      .border({
        width: 1,
        color: this.active ? '#66FFFFFF' : '#6694A3B8'
      })
      .shadow({ radius: 5, color: '#220F172A', offsetX: 0, offsetY: 2 })
      .position({ x: this.leftPct, y: this.topPct })
      .markAnchor({ x: '50%', y: '50%' })
      .onClick(() => {
        this.onTap();
      })
  }
}

/**
 * 智巢 3D 立体精装全屋数字孪生沙盘组件（放大 1:1 推门见厅版）
 * 底层：日/夜双版 3D 精装户型硬件淡入淡出（960x960 紧致放大构图）
 * 中层：ArkUI Canvas 实时渲染暖光照明、空调冷风、电动窗帘、阳台烟雾、净化器波纹与地面投影
 * 上层：预加载全套前后交替迈步 3D 拟人住户精灵（零解码卡顿，双脚真实左右交替）+ 响应式玻璃微标
 */
@Component
export struct HomeFloorPlan {
  @Prop @Watch('syncSnapshot') revision: number = 0;

  onSelectDevice: (deviceId: string) => void = () => {};
  onToggleActuator: (deviceId: string) => void = () => {};
  onToggleCurtain: () => void = () => {};
  onResidentEnterHome: (roomLabel: string) => void = () => {};
  onSleepLightsOff: () => void = () => {};
  onLocalTip: (msg: string) => void = () => {};

  // 舞台尺寸（vp，1:1 正方放大舞台）
  @State stageW: number = 360;
  @State stageH: number = 360;

  // 环境与设备实时状态
  @State virtualTime: string = '08:00';
  @State livingTemp: number = 24.8;
  @State livingLux: number = 480;
  @State livingLightOn: boolean = false;
  @State livingLightOnline: boolean = true;
  @State livingAcOn: boolean = false;
  @State livingAcOnline: boolean = true;
  @State livingAcLevel: number = 24;
  @State curtainOn: boolean = true;
  @State curtainLevel: number = 85;
  @State balconySmoke: number = 16;
  @State sirenOn: boolean = false;
  @State bedroomMotion: number = 1;
  @State bedroomLightOn: boolean = false;
  @State bedroomLightOnline: boolean = true;
  @State purifierOn: boolean = true;
  @State purifierOnline: boolean = true;
  @State purifierLevel: number = 50;
  @State studyLampOn: boolean = false;
  @State studyLampOnline: boolean = true;
  @State entryLockOn: boolean = true;
  @State entryLockOnline: boolean = true;

  // 3D 拟人住户渲染态
  @State resX: number = NODE_SOFA_SEAT.x;
  @State resY: number = NODE_SOFA_SEAT.y;
  @State resRoom: ResidentRoom = 'living';
  @State resPose: ResidentPose | 'walking' = 'sitting_sofa';
  @State resAlpha: number = 1;
  @State resSprite: SpriteKey = 'sitSofa';
  @State resFlipX: boolean = false;
  @State resTiltDeg: number = 0;
  @State resBobVp: number = 0;
  @State bedBreathScale: number = 1.0;
  @State moodText: string = '';
  @State moodDanger: boolean = false;
  @State currentRoomLabel: string = '客厅';

  private store: SmartHomeStore = SmartHomeStore.getInstance();
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;
  private animTimerId: number = -1;
  private animTime: number = 0;
  private lastCmdSeq: number = -1;

  // 寻路与动画内部变量
  private targetRoom: ResidentRoom = 'living';
  private arrivalPose: ResidentPose = 'sitting_sofa';
  private waypoints: Point2D[] = [];
  private walkPhase: number = 0;
  private dirX: number = 1;
  private dirY: number = 0.6;
  private pauseTimer: number = 0;
  private moodTimer: number = 0;
  private pendingLightsOff: boolean = false;
  private wasHot: boolean = false;
  private curtainOpenFrac: number = 0.85;
  private clickMarkerX: number = 0;
  private clickMarkerY: number = 0;
  private clickMarkerLife: number = 0;
  private smokeAlertActive: boolean = false;
  private smokeActionPhase: number = 0;
  private smokePhaseTimer: number = 0;
  private userOverrodeSmokeMove: boolean = false;

  private acParticles: AcParticle[] = [];
  private smokeParticles: SmokeParticle[] = [];

  private mapX(nx: number): number {
    return (nx - CROP_X0) / CROP_W;
  }

  private mapY(ny: number): number {
    return (ny * SRC_H_PX + PAD_TOP_PX) / OUT_H_PX;
  }

  private unmapX(sx: number): number {
    return sx * CROP_W + CROP_X0;
  }

  private unmapY(sy: number): number {
    return (sy * OUT_H_PX - PAD_TOP_PX) / SRC_H_PX;
  }

  aboutToAppear(): void {
    this.acParticles = [];
    for (let i = 0; i < 18; i++) {
      this.acParticles.push({ p: i / 18, lane: (i % 4) - 1.5 });
    }
    this.smokeParticles = [];
    for (let i = 0; i < 16; i++) {
      this.smokeParticles.push({
        p: i / 16,
        dx: ((i * 29) % 10) / 10 - 0.5,
        size: 0.78 + ((i * 17) % 10) / 15
      });
    }

    this.syncSnapshot();
    const cmd = this.store.getResidentCommand();
    this.lastCmdSeq = cmd.seq;
    this.placeResidentImmediately(cmd.room, cmd.pose);
    this.startAnimLoop();
  }

  aboutToDisappear(): void {
    if (this.animTimerId !== -1) {
      clearInterval(this.animTimerId);
      this.animTimerId = -1;
    }
  }

  private startAnimLoop(): void {
    if (this.animTimerId !== -1) {
      return;
    }
    this.animTimerId = setInterval(() => {
      this.tickFrame();
    }, 33);
  }

  private readSensor(id: string, fallback: number): number {
    const dev: BaseDevice | undefined = this.store.getDeviceById(id);
    if (dev instanceof SensorDevice && dev.online) {
      return dev.value;
    }
    return fallback;
  }

  private readOnline(id: string): boolean {
    const dev = this.store.getDeviceById(id);
    return dev ? dev.online : false;
  }

  private readActuatorOn(id: string): boolean {
    const dev = this.store.getDeviceById(id);
    return (dev instanceof ActuatorDevice) && dev.online && dev.powerOn;
  }

  private readActuatorLevel(id: string, fallback: number): number {
    const dev = this.store.getDeviceById(id);
    if (dev instanceof ActuatorDevice) {
      return dev.levelValue;
    }
    return fallback;
  }

  syncSnapshot(): void {
    this.virtualTime = this.store.getCurrentVirtualTimeText();
    this.livingTemp = this.readSensor('sensor_living_temp', 24.8);
    this.livingLux = this.readSensor('sensor_living_light', 480);

    this.livingLightOnline = this.readOnline('act_living_light');
    this.livingLightOn = this.readActuatorOn('act_living_light');
    this.livingAcOnline = this.readOnline('act_living_ac');
    this.livingAcOn = this.readActuatorOn('act_living_ac');
    this.livingAcLevel = this.readActuatorLevel('act_living_ac', 24);

    this.curtainOn = this.readActuatorOn('act_living_curtain');
    this.curtainLevel = this.readActuatorLevel('act_living_curtain', 85);

    this.balconySmoke = this.readSensor('sensor_balcony_smoke', 16);
    this.sirenOn = this.readActuatorOn('act_balcony_siren');

    this.bedroomMotion = this.readSensor('sensor_bedroom_motion', 1);
    this.bedroomLightOnline = this.readOnline('act_bedroom_light');
    this.bedroomLightOn = this.readActuatorOn('act_bedroom_light');
    this.purifierOnline = this.readOnline('act_bedroom_purifier');
    this.purifierOn = this.readActuatorOn('act_bedroom_purifier');
    this.purifierLevel = this.readActuatorLevel('act_bedroom_purifier', 50);

    this.studyLampOnline = this.readOnline('act_study_lamp');
    this.studyLampOn = this.readActuatorOn('act_study_lamp');
    this.entryLockOnline = this.readOnline('act_entry_lock');
    this.entryLockOn = this.readActuatorOn('act_entry_lock');

    if (this.livingTemp > 28.0) {
      this.wasHot = true;
    } else if (this.wasHot && this.livingTemp <= 27.2 && this.livingAcOn) {
      this.wasHot = false;
      this.showMood('😌 凉爽舒适', false, 2.8);
    }

    const smokeNow = this.balconySmoke >= 120 || this.sirenOn;
    const isHomeNow = this.bedroomMotion >= 1 && this.targetRoom !== 'outside' && this.resPose !== 'away';

    const cmd = this.store.getResidentCommand();
    let handledCmd = false;
    if (this.lastCmdSeq !== -1 && cmd.seq !== this.lastCmdSeq) {
      this.lastCmdSeq = cmd.seq;
      handledCmd = true;
      const anchor = this.getDefaultAnchor(cmd.room, cmd.pose);
      this.pendingLightsOff = (cmd.pose === 'sleeping_bed' && this.isDarkAmbient());
      if (cmd.pose === 'smoke_alert') {
        this.smokeAlertActive = true;
        this.smokeActionPhase = 1;
        this.smokePhaseTimer = 0;
        this.userOverrodeSmokeMove = false;
        this.showMood('🚨 发现阳台浓烟！', true, 1.8);
      } else if (!smokeNow || cmd.pose === 'away' || cmd.pose === 'sleeping_bed') {
        this.smokeAlertActive = false;
        this.smokeActionPhase = 0;
      }
      this.routeResidentTo(cmd.room, anchor.x, anchor.y, cmd.pose);
    }

    // 响应手动拉高烟雾传感器或自愈消警：自动触发应急动作 / 烟散后松一口气回沙发
    if (smokeNow && !this.smokeAlertActive && isHomeNow && !handledCmd) {
      this.smokeAlertActive = true;
      this.smokeActionPhase = 1;
      this.smokePhaseTimer = 0;
      this.userOverrodeSmokeMove = false;
      this.showMood('🚨 发现阳台浓烟！', true, 1.8);
      this.routeResidentTo('living', NODE_SMOKE_CHECK.x, NODE_SMOKE_CHECK.y, 'smoke_alert');
    } else if (!smokeNow && this.smokeAlertActive) {
      this.smokeAlertActive = false;
      this.smokeActionPhase = 0;
      this.smokePhaseTimer = 0;
      this.userOverrodeSmokeMove = false;
      if (isHomeNow && !handledCmd) {
        this.showMood('😮‍💨 烟雾散了，安全了！', false, 2.8);
        this.routeResidentTo('living', NODE_SOFA_SEAT.x, NODE_SOFA_SEAT.y, 'sitting_sofa');
      }
    }
  }

  private getDefaultAnchor(room: ResidentRoom, pose: ResidentPose): Point2D {
    if (room === 'outside' || pose === 'away') {
      return NODE_OUTSIDE;
    }
    if (pose === 'smoke_alert') {
      return NODE_SMOKE_CHECK;
    }
    if (room === 'bedroom') {
      return pose === 'sleeping_bed' ? NODE_BED_LIE : NODE_BED_SIDE;
    }
    if (room === 'study') {
      return pose === 'sitting_desk' ? NODE_DESK_CHAIR : NODE_STUDY_FLOOR;
    }
    if (room === 'balcony') {
      return NODE_BALC_SPOT;
    }
    return pose === 'sitting_sofa' ? NODE_SOFA_SEAT : NODE_LIVING_HUB;
  }

  private placeResidentImmediately(room: ResidentRoom, pose: ResidentPose): void {
    const pt = this.getDefaultAnchor(room, pose);
    this.resX = pt.x;
    this.resY = pt.y;
    this.resRoom = room;
    this.targetRoom = room;
    this.resPose = pose;
    this.arrivalPose = pose;
    this.waypoints = [];
    this.resAlpha = pose === 'away' ? 0 : 1;
    this.currentRoomLabel = this.getRoomLabel(room);
    this.refreshSpriteState(false);
  }

  private getRoomLabel(room: ResidentRoom): string {
    if (room === 'study') { return '书房'; }
    if (room === 'bedroom') { return '主卧'; }
    if (room === 'balcony') { return '阳台'; }
    if (room === 'outside') { return '已离家'; }
    return '客厅';
  }

  private isDarkAmbient(): boolean {
    return this.livingLux < 150;
  }

  private isRoomLitForResident(): boolean {
    if (!this.isDarkAmbient()) {
      return true;
    }
    const r = this.resPose === 'walking' ? this.targetRoom : this.resRoom;
    if (r === 'bedroom') { return this.bedroomLightOn; }
    if (r === 'study') { return this.studyLampOn; }
    return this.livingLightOn;
  }

  private getDarkSpriteOpacity(): number {
    if (!this.isDarkAmbient()) {
      return 0;
    }
    return this.isRoomLitForResident() ? 0.28 : 1.0;
  }

  private showMood(text: string, danger: boolean, durationSec: number): void {
    this.moodText = text;
    this.moodDanger = danger;
    this.moodTimer = durationSec;
  }

  private inferRoomFromPos(x: number, y: number): ResidentRoom {
    if (x < 0.435 && y < 0.465) {
      return 'study';
    }
    if (x < 0.505 && y >= 0.545) {
      return 'bedroom';
    }
    if (x >= 0.675 && y < 0.485) {
      return 'balcony';
    }
    if (x >= 0.735 && y >= 0.695) {
      return 'outside';
    }
    return 'living';
  }

  private pushUniquePt(pts: Point2D[], pt: Point2D): void {
    if (pts.length > 0) {
      const last = pts[pts.length - 1];
      if (Math.hypot(last.x - pt.x, last.y - pt.y) < 0.015) {
        return;
      }
    }
    pts.push(pt);
  }

  private routeResidentTo(destRoom: ResidentRoom, destX: number, destY: number, arrivalPose: ResidentPose): void {
    const curRoom: ResidentRoom = (this.resPose === 'away' && this.resAlpha < 0.25)
      ? 'outside'
      : this.inferRoomFromPos(this.resX, this.resY);
    this.resRoom = curRoom;
    this.targetRoom = destRoom;
    this.arrivalPose = arrivalPose;
    this.currentRoomLabel = this.getRoomLabel(destRoom);
    this.pauseTimer = 0;

    // 已处于屋外离家态时重复触发离家，保持屋外隐身不回屋
    if (destRoom === 'outside' && curRoom === 'outside' && this.resAlpha < 0.25) {
      this.resX = NODE_OUTSIDE.x;
      this.resY = NODE_OUTSIDE.y;
      this.waypoints = [];
      this.resPose = 'away';
      this.resAlpha = 0;
      this.refreshSpriteState(false);
      return;
    }

    if (destRoom !== 'outside' && curRoom === 'outside' && this.resAlpha < 0.25) {
      this.resX = NODE_OUTSIDE.x;
      this.resY = NODE_OUTSIDE.y;
    }

    const pts: Point2D[] = [];
    if (this.resPose === 'sitting_sofa') {
      this.pushUniquePt(pts, NODE_SOFA_APP);
    } else if (this.resPose === 'sleeping_bed') {
      this.pushUniquePt(pts, NODE_BED_SIDE);
    } else if (this.resPose === 'sitting_desk') {
      this.pushUniquePt(pts, NODE_STUDY_FLOOR);
    }

    if (curRoom !== destRoom) {
      if (curRoom === 'study') {
        this.pushUniquePt(pts, NODE_DOOR_STUDY);
        this.pushUniquePt(pts, NODE_LIVING_UP);
        this.pushUniquePt(pts, NODE_LIVING_HUB);
      } else if (curRoom === 'bedroom') {
        this.pushUniquePt(pts, NODE_BED_SIDE);
        this.pushUniquePt(pts, NODE_DOOR_BED);
        this.pushUniquePt(pts, NODE_LIVING_HUB);
      } else if (curRoom === 'balcony') {
        this.pushUniquePt(pts, NODE_BALC_DOOR);
        this.pushUniquePt(pts, NODE_LIVING_HUB);
      } else if (curRoom === 'outside') {
        this.pushUniquePt(pts, NODE_ENTRY_IN);
        this.pushUniquePt(pts, NODE_LIVING_HUB);
      } else if (curRoom === 'living' && destRoom === 'study') {
        this.pushUniquePt(pts, NODE_LIVING_UP);
      }

      if (destRoom === 'outside') {
        this.pushUniquePt(pts, NODE_ENTRY_IN);
        this.pushUniquePt(pts, NODE_OUTSIDE);
      } else if (destRoom === 'study') {
        if (curRoom !== 'living') {
          this.pushUniquePt(pts, NODE_LIVING_UP);
        }
        this.pushUniquePt(pts, NODE_DOOR_STUDY);
        if (arrivalPose === 'sitting_desk') {
          this.pushUniquePt(pts, NODE_STUDY_FLOOR);
          this.pushUniquePt(pts, NODE_DESK_CHAIR);
        } else {
          this.pushUniquePt(pts, { x: destX, y: destY });
        }
      } else if (destRoom === 'bedroom') {
        this.pushUniquePt(pts, NODE_DOOR_BED);
        if (arrivalPose === 'sleeping_bed') {
          this.pushUniquePt(pts, NODE_BED_SIDE);
          this.pushUniquePt(pts, NODE_BED_LIE);
        } else {
          this.pushUniquePt(pts, { x: destX, y: destY });
        }
      } else if (destRoom === 'balcony') {
        this.pushUniquePt(pts, NODE_BALC_DOOR);
        this.pushUniquePt(pts, { x: destX, y: destY });
      } else {
        if (arrivalPose === 'sitting_sofa') {
          this.pushUniquePt(pts, NODE_SOFA_APP);
          this.pushUniquePt(pts, NODE_SOFA_SEAT);
        } else {
          this.pushUniquePt(pts, { x: destX, y: destY });
        }
      }
    } else {
      if (arrivalPose === 'sleeping_bed') {
        this.pushUniquePt(pts, NODE_BED_SIDE);
        this.pushUniquePt(pts, NODE_BED_LIE);
      } else if (arrivalPose === 'sitting_sofa') {
        this.pushUniquePt(pts, NODE_SOFA_APP);
        this.pushUniquePt(pts, NODE_SOFA_SEAT);
      } else if (arrivalPose === 'sitting_desk') {
        this.pushUniquePt(pts, NODE_STUDY_FLOOR);
        this.pushUniquePt(pts, NODE_DESK_CHAIR);
      } else {
        this.pushUniquePt(pts, { x: destX, y: destY });
      }
    }

    this.waypoints = pts;
    this.resPose = 'walking';
    this.refreshSpriteState(true);
  }

  private refreshSpriteState(moving: boolean): void {
    if (this.resPose === 'sleeping_bed') {
      this.resSprite = 'sleepBed';
      this.resFlipX = false;
      this.resTiltDeg = 0;
      this.resBobVp = 0;
      this.bedBreathScale = 1.0 + Math.sin(this.animTime * 1.8) * 0.024;
      return;
    }
    if (this.resPose === 'sitting_sofa') {
      this.resSprite = 'sitSofa';
      this.resFlipX = false;
      this.resTiltDeg = 0;
      this.resBobVp = Math.sin(this.animTime * 2.0) * 0.5;
      return;
    }
    if (this.resPose === 'sitting_desk') {
      this.resSprite = 'sitDesk';
      this.resFlipX = false;
      this.resTiltDeg = Math.sin(this.animTime * 6.5) * 0.9;
      this.resBobVp = Math.sin(this.animTime * 6.5) * 0.35;
      return;
    }
    if (this.resPose === 'smoke_alert') {
      // 烟雾应急动作：手持手机查看告警 + 另一只手快速上下挥手扇烟
      const waveHigh = Math.floor(this.animTime * 4.6) % 2 === 0;
      this.resSprite = waveHigh ? 'smoke1' : 'smoke2';
      this.resFlipX = false; // 始终面向右上阳台烟雾源挥手查看
      this.resTiltDeg = waveHigh ? 1.8 : -1.2;
      this.resBobVp = Math.abs(Math.sin(this.animTime * 9.0)) * 1.4;
      return;
    }

    const facingBack = this.dirY < -0.12;
    if (!moving) {
      this.resSprite = facingBack ? 'walkB0' : 'idle';
      this.resFlipX = facingBack ? (this.dirX > 0) : (this.dirX < 0);
      this.resTiltDeg = 0;
      this.resBobVp = Math.sin(this.animTime * 2.0) * 0.5;
      return;
    }

    // 真实四拍交替迈步循环：左脚迈出 -> 并步过渡 -> 右脚迈出 -> 并步过渡（前后双向完整支持）
    const stepIdx = Math.floor((this.walkPhase / Math.PI) * 2) % 4;
    this.resBobVp = Math.abs(Math.sin(this.walkPhase)) * 2.6;
    if (facingBack) {
      this.resSprite = (stepIdx === 0) ? 'walkB1' : ((stepIdx === 2) ? 'walkB2' : 'walkB0');
      this.resFlipX = this.dirX > 0;
      this.resTiltDeg = Math.sin(this.walkPhase) * 2.2;
    } else {
      this.resSprite = (stepIdx === 0) ? 'walkF1' : ((stepIdx === 2) ? 'walkF2' : 'idle');
      this.resFlipX = this.dirX < 0;
      this.resTiltDeg = Math.sin(this.walkPhase) * 2.0;
    }
  }

  private tickFrame(): void {
    this.animTime += 0.033;

    const targetCurtain = this.curtainOn ? (this.curtainLevel / 100) : 0;
    this.curtainOpenFrac += (targetCurtain - this.curtainOpenFrac) * 0.12;

    if (this.clickMarkerLife > 0) {
      this.clickMarkerLife = Math.max(0, this.clickMarkerLife - 0.04);
    }

    if (this.pauseTimer > 0) {
      this.pauseTimer = Math.max(0, this.pauseTimer - 0.033);
    }

    if (this.moodTimer > 0) {
      this.moodTimer = Math.max(0, this.moodTimer - 0.033);
      if (this.moodTimer <= 0) {
        this.moodText = '';
        this.moodDanger = false;
      }
    }

    const smokeEmergency = this.balconySmoke >= 120 || this.sirenOn;
    if (smokeEmergency && this.bedroomMotion >= 1 && this.resPose !== 'away') {
      if (this.resPose === 'smoke_alert' && !this.userOverrodeSmokeMove) {
        this.smokePhaseTimer += 0.033;
        if (this.smokeActionPhase === 1) {
          this.moodText = '👋 挥手散烟 · 查看警报';
          this.moodDanger = true;
          this.moodTimer = 0.5;
          if (this.smokePhaseTimer >= 2.3) {
            this.smokeActionPhase = 2;
            this.smokePhaseTimer = 0;
            this.showMood('🏃 远离烟源 · 查净化器', true, 1.8);
            this.routeResidentTo('living', NODE_SAFE_PURIFIER.x, NODE_SAFE_PURIFIER.y, 'smoke_alert');
          }
        } else if (this.smokeActionPhase === 2) {
          this.moodText = '🌀 强力排烟净化中…';
          this.moodDanger = true;
          this.moodTimer = 0.5;
          if (this.smokePhaseTimer >= 2.5) {
            this.smokeActionPhase = 3;
            this.smokePhaseTimer = 0;
            this.showMood('📱 监控烟雾 · 随时撤离', true, 1.8);
            this.routeResidentTo('living', NODE_LIVING_HUB.x, NODE_LIVING_HUB.y, 'smoke_alert');
          }
        } else {
          this.moodText = '😷 阳台浓烟 · 强排烟中';
          this.moodDanger = true;
          this.moodTimer = 0.5;
          if (this.smokePhaseTimer >= 2.6) {
            this.smokeActionPhase = 1;
            this.smokePhaseTimer = 0;
            this.showMood('🚨 再次确认阳台烟情', true, 1.6);
            this.routeResidentTo('living', NODE_SMOKE_CHECK.x, NODE_SMOKE_CHECK.y, 'smoke_alert');
          }
        }
      } else if (this.moodTimer <= 0) {
        this.moodText = '🚨 阳台有烟! 紧急处理';
        this.moodDanger = true;
        this.moodTimer = 0.5;
      }
    } else if (this.resPose === 'sitting_sofa' && this.livingTemp > 28.0 && this.bedroomMotion >= 1) {
      this.moodText = '🥵 有点热';
      this.moodDanger = true;
      this.moodTimer = 0.5;
    }

    let isMoving = false;
    if (this.waypoints.length > 0 && this.pauseTimer <= 0) {
      const next = this.waypoints[0];
      const dx = next.x - this.resX;
      const dy = next.y - this.resY;
      const dist = Math.hypot(dx, dy);
      const isUrgent = smokeEmergency && this.arrivalPose === 'smoke_alert';
      const speed = isUrgent ? 0.0112 : 0.0085;

      if (dist > 0.001) {
        this.dirX = dx / dist;
        this.dirY = dy / dist;
      }

      if (dist <= speed) {
        this.resX = next.x;
        this.resY = next.y;
        this.resRoom = this.inferRoomFromPos(this.resX, this.resY);
        this.waypoints.shift();

        const atEntry = Math.hypot(this.resX - NODE_ENTRY_IN.x, this.resY - NODE_ENTRY_IN.y) < 0.016;
        if (atEntry && this.waypoints.length > 0) {
          this.pauseTimer = 0.28;
          this.showMood(this.targetRoom === 'outside' ? '🔒 锁门离家' : '👟 换鞋回家', false, 1.3);
        }

        if (this.waypoints.length === 0) {
          this.resRoom = this.targetRoom;
          this.resPose = this.arrivalPose;
          if (this.resPose === 'away') {
            this.resAlpha = 0;
          }
          if (this.resPose === 'sleeping_bed' && this.pendingLightsOff) {
            this.pendingLightsOff = false;
            this.onSleepLightsOff();
          }
        }
      } else {
        this.resX += (dx / dist) * speed;
        this.resY += (dy / dist) * speed;
        this.resRoom = this.inferRoomFromPos(this.resX, this.resY);
        this.walkPhase += isUrgent ? 0.52 : 0.40;
        isMoving = true;
      }
    }

    // 跨出防盗门最后一步边走边淡出，出屋后立刻彻底消失
    let targetAlpha = 1;
    if (this.resPose === 'away' && this.waypoints.length === 0) {
      targetAlpha = 0;
    } else if (this.targetRoom === 'outside' && this.waypoints.length === 1) {
      const outDist = Math.hypot(NODE_OUTSIDE.x - this.resX, NODE_OUTSIDE.y - this.resY);
      targetAlpha = this.clampVal(outDist / 0.11, 0, 1);
    }
    this.resAlpha += (targetAlpha - this.resAlpha) * 0.28;
    if (targetAlpha === 0 && this.resAlpha < 0.04) {
      this.resAlpha = 0;
    }

    this.refreshSpriteState(isMoving);

    if (this.canvasReady) {
      this.drawVfxCanvas();
    }
  }

  private getHouseHeightVp(): number {
    return this.stageH * (SRC_H_PX / OUT_H_PX);
  }

  private getCharWidthVp(): number {
    const h = this.getCharHeightVp();
    if (this.resSprite === 'sleepBed') {
      return this.stageW * (0.22 / CROP_W);
    }
    if (this.resSprite === 'sitDesk') {
      return h * (156 / 260);
    }
    if (this.resSprite === 'sitSofa') {
      return h * (130 / 260);
    }
    // 走路/站立/挥手应急态统一固定外框宽度，切换帧零布局抖动
    return h * (156 / 260);
  }

  private getCharHeightVp(): number {
    if (this.resSprite === 'sleepBed') {
      return this.stageW * (0.22 / CROP_W) * (200 / 240);
    }
    const hh = this.getHouseHeightVp();
    if (this.resSprite === 'sitSofa') {
      return hh * 0.175;
    }
    if (this.resSprite === 'sitDesk') {
      return hh * 0.168;
    }
    return hh * 0.195;
  }

  private getCharLeftVp(): number {
    const w = this.getCharWidthVp();
    const sx = this.mapX(this.resX) * this.stageW;
    if (this.resSprite === 'sleepBed') {
      return sx - w * (76 / 240);
    }
    const xOff = this.resSprite === 'sitSofa' ? 3.5 : (this.resSprite === 'sitDesk' ? -1 : 0);
    return sx + xOff - w / 2;
  }

  private getCharTopVp(): number {
    const h = this.getCharHeightVp();
    const sy = this.mapY(this.resY) * this.stageH;
    if (this.resSprite === 'sleepBed') {
      return sy - h * (66 / 200);
    }
    const yOff = this.resSprite === 'sitSofa' ? 14 : (this.resSprite === 'sitDesk' ? 11 : 2);
    return sy + yOff - h - this.resBobVp;
  }

  private clampVal(v: number, lo: number, hi: number): number {
    return Math.max(lo, Math.min(hi, v));
  }

  private handleStageTap(tapX: number, tapY: number): void {
    if (this.stageW <= 0 || this.stageH <= 0) {
      return;
    }
    const nx = this.unmapX(tapX / this.stageW);
    const ny = this.unmapY(tapY / this.stageH);

    if (nx < 0.15 || nx > 0.87 || ny < 0.17 || ny > 0.84) {
      return;
    }

    // 1. 直接点击客厅落地推拉门/窗帘区域 -> 一键拉合电动窗帘
    if (nx >= 0.59 && nx <= 0.725 && ny >= 0.24 && ny <= 0.445) {
      this.clickMarkerX = nx;
      this.clickMarkerY = ny;
      this.clickMarkerLife = 1.0;
      this.onToggleCurtain();
      return;
    }

    const wasAway = this.bedroomMotion < 1 || this.resRoom === 'outside';
    this.userOverrodeSmokeMove = true;

    // 2. 点击左下主卧大床 -> 躺上枕头盖被（夜间自动熄灯）
    const bedDist = Math.hypot((nx - 0.30) / 0.095, (ny - 0.64) / 0.082);
    if (bedDist <= 1.0) {
      this.clickMarkerX = NODE_BED_LIE.x;
      this.clickMarkerY = NODE_BED_LIE.y;
      this.clickMarkerLife = 1.0;
      this.pendingLightsOff = this.isDarkAmbient();
      if (wasAway) {
        this.onResidentEnterHome('主卧');
      } else {
        this.onLocalTip(this.isDarkAmbient() ? '前往主卧大床，躺下盖被后自动熄灯' : '前往主卧大床躺下小憩');
      }
      this.routeResidentTo('bedroom', NODE_BED_LIE.x, NODE_BED_LIE.y, 'sleeping_bed');
      return;
    }

    // 3. 点击中部客厅 L 型沙发 -> 舒适落座
    if (nx >= 0.43 && nx <= 0.585 && ny >= 0.36 && ny <= 0.49) {
      this.clickMarkerX = NODE_SOFA_SEAT.x;
      this.clickMarkerY = NODE_SOFA_SEAT.y;
      this.clickMarkerLife = 1.0;
      if (wasAway) {
        this.onResidentEnterHome('客厅沙发');
      } else {
        this.onLocalTip('前往客厅 L 型沙发舒适落座');
      }
      this.routeResidentTo('living', NODE_SOFA_SEAT.x, NODE_SOFA_SEAT.y, 'sitting_sofa');
      return;
    }

    // 4. 点击左上独立书房书桌/转椅 -> 坐进转椅办公
    if (nx >= 0.22 && nx <= 0.35 && ny >= 0.26 && ny <= 0.39) {
      this.clickMarkerX = NODE_DESK_CHAIR.x;
      this.clickMarkerY = NODE_DESK_CHAIR.y;
      this.clickMarkerLife = 1.0;
      if (wasAway) {
        this.onResidentEnterHome('独立书房');
      } else {
        this.onLocalTip('进入独立书房，面对显示器办公');
      }
      this.routeResidentTo('study', NODE_DESK_CHAIR.x, NODE_DESK_CHAIR.y, 'sitting_desk');
      return;
    }

    // 5. 其余任意房间空地板 -> 点哪走哪自由寻路
    let destRoom: ResidentRoom = 'living';
    let tx = nx;
    let ty = ny;

    if (nx < 0.44 && ny < 0.46) {
      destRoom = 'study';
      tx = this.clampVal(nx, 0.30, 0.40);
      ty = this.clampVal(ny, 0.32, 0.41);
    } else if (nx < 0.51 && ny >= 0.56) {
      destRoom = 'bedroom';
      tx = this.clampVal(nx, 0.36, 0.48);
      ty = this.clampVal(ny, 0.62, 0.77);
    } else if (nx >= 0.66 && ny < 0.50) {
      if (this.balconySmoke >= 120 || this.sirenOn) {
        this.onLocalTip('阳台烟雾告警中！为保证安全暂不走入阳台');
        return;
      }
      destRoom = 'balcony';
      tx = this.clampVal(nx, 0.69, 0.82);
      ty = this.clampVal(ny, 0.36, 0.46);
    } else {
      destRoom = 'living';
      tx = this.clampVal(nx, 0.47, 0.69);
      ty = this.clampVal(ny, 0.48, 0.67);
    }

    this.clickMarkerX = tx;
    this.clickMarkerY = ty;
    this.clickMarkerLife = 1.0;
    this.pendingLightsOff = false;

    if (wasAway) {
      this.onResidentEnterHome(this.getRoomLabel(destRoom));
    } else {
      this.onLocalTip(`正自由走往「${this.getRoomLabel(destRoom)}」指定位置`);
    }
    this.routeResidentTo(destRoom, tx, ty, 'standing');
  }

  private drawWarmGlow(w: number, h: number, nx: number, ny: number, rx: number, ry: number, intensity: number): void {
    const gx = this.mapX(nx) * w;
    const gy = this.mapY(ny) * h;
    const radX = (rx / CROP_W) * w;
    const radY = (ry * (SRC_H_PX / OUT_H_PX)) * h;
    const grad = this.ctx.createRadialGradient(gx, gy, 2, gx, gy, radX);
    grad.addColorStop(0, `rgba(255, 224, 130, ${intensity})`);
    grad.addColorStop(0.55, `rgba(255, 196, 77, ${intensity * 0.42})`);
    grad.addColorStop(1, 'rgba(255, 196, 77, 0)');
    this.ctx.fillStyle = grad;
    this.ctx.beginPath();
    this.ctx.ellipse(gx, gy, radX, radY, 0, 0, Math.PI * 2);
    this.ctx.fill();
  }

  private drawVfxCanvas(): void {
    const w = this.ctx.width;
    const h = this.ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }

    this.ctx.clearRect(0, 0, w, h);
    const s = w / 390;
    const dark = this.isDarkAmbient();

    // 1. 三房间独立暖光光晕
    if (this.livingLightOn) {
      this.drawWarmGlow(w, h, 0.575, 0.515, 0.21, 0.16, dark ? 0.55 : 0.22);
    }
    if (this.studyLampOn) {
      this.drawWarmGlow(w, h, 0.252, 0.305, 0.06, 0.06, dark ? 0.72 : 0.28);
      this.drawWarmGlow(w, h, 0.310, 0.325, 0.14, 0.11, dark ? 0.45 : 0.18);
    }
    if (this.bedroomLightOn) {
      this.drawWarmGlow(w, h, 0.316, 0.538, 0.055, 0.055, dark ? 0.78 : 0.32);
      this.drawWarmGlow(w, h, 0.335, 0.655, 0.16, 0.13, dark ? 0.44 : 0.18);
    }

    // 2. 客厅通阳台落地推拉门电动窗帘开合动画
    const closedFrac = 1 - this.curtainOpenFrac;
    if (closedFrac > 0.08) {
      const half = Math.min(0.49, closedFrac * 0.48);
      const drawDrape = (f1: number, f2: number): void => {
        const x1 = this.mapX(0.590 + (0.726 - 0.590) * f1) * w;
        const y1 = this.mapY(0.232 + (0.340 - 0.232) * f1) * h;
        const x2 = this.mapX(0.590 + (0.726 - 0.590) * f2) * w;
        const y2 = this.mapY(0.232 + (0.340 - 0.232) * f2) * h;
        const x3 = this.mapX(0.590 + (0.726 - 0.590) * f2) * w;
        const y3 = this.mapY(0.405 + (0.505 - 0.405) * f2) * h;
        const x4 = this.mapX(0.590 + (0.726 - 0.590) * f1) * w;
        const y4 = this.mapY(0.405 + (0.505 - 0.405) * f1) * h;
        this.ctx.beginPath();
        this.ctx.moveTo(x1, y1);
        this.ctx.lineTo(x2, y2);
        this.ctx.lineTo(x3, y3);
        this.ctx.lineTo(x4, y4);
        this.ctx.closePath();
        this.ctx.fillStyle = dark ? 'rgba(51, 65, 85, 0.88)' : 'rgba(148, 163, 184, 0.82)';
        this.ctx.fill();
      };
      drawDrape(0, half);
      drawDrape(1 - half, 1);
    }

    // 3. 客厅挂机空调动态蓝色冷风气流
    if (this.livingAcOn) {
      const ox = this.mapX(0.496) * w;
      const oy = this.mapY(0.286) * h;
      this.ctx.beginPath();
      this.ctx.arc(this.mapX(0.518) * w, this.mapY(0.268) * h, 2.4 * s, 0, Math.PI * 2);
      this.ctx.fillStyle = '#38BDF8';
      this.ctx.fill();

      for (let i = 0; i < this.acParticles.length; i++) {
        const p = this.acParticles[i];
        const prog = (p.p + this.animTime * 0.48) % 1;
        const px = ox + prog * (0.125 / CROP_W) * w + p.lane * 8 * s * (0.4 + prog);
        const py = oy + prog * (0.145 * SRC_H_PX / OUT_H_PX) * h + Math.sin(prog * 6 + p.lane) * 3.5 * s;
        const alpha = Math.sin(prog * Math.PI) * 0.85;
        this.ctx.beginPath();
        this.ctx.moveTo(px - 5 * s, py - 5 * s);
        this.ctx.quadraticCurveTo(px, py - 1 * s, px + 5 * s, py + 4 * s);
        this.ctx.strokeStyle = `rgba(56, 189, 248, ${alpha})`;
        this.ctx.lineWidth = (2.1 - prog * 0.85) * s;
        this.ctx.lineCap = 'round';
        this.ctx.stroke();
      }
    }

    // 4. 主卧圆柱净化器青绿气流波纹
    if (this.purifierOn) {
      const px = this.mapX(0.371) * w;
      const py = this.mapY(0.765) * h;
      this.ctx.beginPath();
      this.ctx.ellipse(px, py, 6.2 * s, 3.2 * s, 0, 0, Math.PI * 2);
      this.ctx.strokeStyle = '#34D399';
      this.ctx.lineWidth = 1.6 * s;
      this.ctx.stroke();

      const speed = this.purifierLevel >= 80 ? 1.05 : 0.52;
      for (let i = 0; i < 2; i++) {
        const prog = (this.animTime * speed + i * 0.5) % 1;
        this.ctx.beginPath();
        this.ctx.ellipse(px, py - prog * 22 * s, (6 + prog * 14) * s, (3 + prog * 7) * s, 0, 0, Math.PI * 2);
        this.ctx.strokeStyle = `rgba(52, 211, 153, ${(1 - prog) * 0.75})`;
        this.ctx.lineWidth = 1.4 * s;
        this.ctx.stroke();
      }
    }

    // 5. 阳台动态上升烟雾 + 声光报警红圈
    if (this.balconySmoke >= 80 || this.sirenOn) {
      const intensity = Math.max(this.sirenOn ? 0.65 : 0, Math.min(1, (this.balconySmoke - 60) / 110));
      const bx = this.mapX(0.76) * w;
      const by = this.mapY(0.39) * h;
      const flash = 0.5 + 0.5 * Math.sin(this.animTime * 6.5);

      if (this.balconySmoke >= 120 || this.sirenOn) {
        const bg = this.ctx.createRadialGradient(bx, by, 4, bx, by, (0.14 / CROP_W) * w);
        bg.addColorStop(0, `rgba(239, 68, 68, ${(0.24 + flash * 0.22) * intensity})`);
        bg.addColorStop(1, 'rgba(239, 68, 68, 0)');
        this.ctx.fillStyle = bg;
        this.ctx.beginPath();
        this.ctx.ellipse(bx, by, (0.14 / CROP_W) * w, (0.10 * SRC_H_PX / OUT_H_PX) * h, 0, 0, Math.PI * 2);
        this.ctx.fill();

        const ax = this.mapX(0.715) * w;
        const ay = this.mapY(0.295) * h;
        const ap = (this.animTime * 1.6) % 1;
        this.ctx.beginPath();
        this.ctx.arc(ax, ay, (4 + ap * 15) * s, 0, Math.PI * 2);
        this.ctx.strokeStyle = `rgba(239, 68, 68, ${1 - ap})`;
        this.ctx.lineWidth = 2 * s;
        this.ctx.stroke();
        this.ctx.beginPath();
        this.ctx.arc(ax, ay, 3.6 * s, 0, Math.PI * 2);
        this.ctx.fillStyle = '#EF4444';
        this.ctx.fill();
      }

      if (this.balconySmoke >= 80) {
        for (let i = 0; i < this.smokeParticles.length; i++) {
          const p = this.smokeParticles[i];
          const prog = (p.p + this.animTime * 0.34) % 1;
          const sx = this.mapX(0.765 + p.dx * 0.08 + Math.sin(prog * 5 + p.dx * 4) * 0.014) * w;
          const sy = this.mapY(0.42 - prog * 0.19) * h;
          const rad = (7 + prog * 17) * p.size * s;
          const sg = this.ctx.createRadialGradient(sx, sy, 1, sx, sy, rad);
          const a = Math.sin(prog * Math.PI) * 0.50 * intensity;
          sg.addColorStop(0, this.balconySmoke >= 120 ? `rgba(248, 113, 113, ${a})` : `rgba(148, 163, 184, ${a})`);
          sg.addColorStop(0.6, `rgba(148, 163, 184, ${a * 0.8})`);
          sg.addColorStop(1, 'rgba(148, 163, 184, 0)');
          this.ctx.fillStyle = sg;
          this.ctx.beginPath();
          this.ctx.arc(sx, sy, rad, 0, Math.PI * 2);
          this.ctx.fill();
        }
      }
    }

    // 6. 入户防盗门智能门锁状态灯
    const lx = this.mapX(0.736) * w;
    const ly = this.mapY(0.642) * h;
    this.ctx.beginPath();
    this.ctx.arc(lx, ly, 4.2 * s, 0, Math.PI * 2);
    this.ctx.fillStyle = !this.entryLockOnline ? '#94A3B8' : (this.entryLockOn ? '#10B981' : '#F97316');
    this.ctx.fill();
    this.ctx.strokeStyle = '#FFFFFF';
    this.ctx.lineWidth = 1.2 * s;
    this.ctx.stroke();

    // 7. 自由点走落点波纹
    if (this.clickMarkerLife > 0.02) {
      const mx = this.mapX(this.clickMarkerX) * w;
      const my = this.mapY(this.clickMarkerY) * h;
      const ring = 1 - this.clickMarkerLife;
      this.ctx.beginPath();
      this.ctx.ellipse(mx, my, (6 + ring * 16) * s, (3.2 + ring * 8.5) * s, 0, 0, Math.PI * 2);
      this.ctx.strokeStyle = `rgba(56, 189, 248, ${this.clickMarkerLife * 0.9})`;
      this.ctx.lineWidth = 1.8 * s;
      this.ctx.stroke();
    }

    // 8. 住户脚底柔和阴影 + 红外感知微环（或睡眠 zZ 气泡）
    if (this.resAlpha > 0.05) {
      const rx = this.mapX(this.resX) * w;
      const ry = this.mapY(this.resY) * h;
      if (this.resPose === 'sleeping_bed') {
        for (let i = 0; i < 2; i++) {
          const zp = (this.animTime * 0.36 + i * 0.5) % 1;
          const zx = rx + (-8 + Math.sin(zp * 4 + i) * 3.5 + zp * 5) * s;
          const zy = ry + (-12 - zp * 20) * s;
          const za = Math.sin(zp * Math.PI) * 0.9;
          this.ctx.font = `bold ${Math.round((9 + zp * 4) * s)}vp sans-serif`;
          this.ctx.fillStyle = dark ? `rgba(186, 230, 253, ${za})` : `rgba(99, 102, 241, ${za})`;
          this.ctx.fillText(i === 0 ? 'z' : 'Z', zx, zy);
        }
      } else {
        const pulse = (this.animTime * 0.68) % 1;
        const isSmokePose = this.resPose === 'smoke_alert';
        this.ctx.beginPath();
        this.ctx.ellipse(rx, ry + 1 * s, (8 + pulse * 11) * s, (4.2 + pulse * 6) * s, 0, 0, Math.PI * 2);
        this.ctx.strokeStyle = isSmokePose
          ? `rgba(239, 68, 68, ${(1 - pulse) * 0.72 * this.resAlpha})`
          : `rgba(16, 185, 129, ${(1 - pulse) * 0.38 * this.resAlpha})`;
        this.ctx.lineWidth = (isSmokePose ? 1.6 : 1.15) * s;
        this.ctx.stroke();

        // 烟雾挥手扇风动态气流弧线
        if (isSmokePose) {
          for (let i = 0; i < 2; i++) {
            const wp = (this.animTime * 2.4 + i * 0.5) % 1;
            const wx = rx + (14 + wp * 13) * s;
            const wy = ry - (30 + Math.sin(wp * Math.PI) * 8) * s;
            const wa = Math.sin(wp * Math.PI) * 0.78;
            this.ctx.beginPath();
            this.ctx.arc(wx, wy, (6 + wp * 7) * s, -0.75, 0.75);
            this.ctx.strokeStyle = `rgba(255, 255, 255, ${wa})`;
            this.ctx.lineWidth = 1.6 * s;
            this.ctx.lineCap = 'round';
            this.ctx.stroke();
          }
        }

        this.ctx.beginPath();
        this.ctx.ellipse(rx + 1.5 * s, ry + 1.5 * s, 10.5 * s, 5.0 * s, 0, 0, Math.PI * 2);
        this.ctx.fillStyle = dark ? `rgba(0,0,0,${0.48 * this.resAlpha})` : `rgba(15,23,42,${0.22 * this.resAlpha})`;
        this.ctx.fill();
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底层 1：3D 日间精装户型渲染（紧致放大 960x960）
      Image($r('app.media.smart_home_3d_day'))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)

      // 底层 2：像素对齐 3D 夜间月光渲染（硬件加速淡入淡出）
      Image($r('app.media.smart_home_3d_night'))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .opacity(this.isDarkAmbient() ? 1 : 0)
        .animation({ duration: 600, curve: Curve.EaseInOut })

      // 中层：实时 Canvas 光影/窗帘/冷风/烟雾/净化器/门锁/投影层
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .onReady(() => {
          this.canvasReady = true;
          this.drawVfxCanvas();
        })

      // 角色层：全套走路/姿态精灵常驻预加载（零解码延迟，双脚真实四拍交替迈步）
      Stack({ alignContent: Alignment.Bottom }) {
        // 1. 站立/并步过渡 (idle)
        Stack() {
          Image($r('app.media.char_idle')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_idle_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width(this.getCharHeightVp() * (79 / 260))
        .height('100%')
        .opacity(this.resSprite === 'idle' ? 1 : 0)

        // 2. 正向迈步 A (walkF1: 右脚前左脚后)
        Stack() {
          Image($r('app.media.char_walk_f1')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_walk_f1_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width(this.getCharHeightVp() * (117 / 260))
        .height('100%')
        .opacity(this.resSprite === 'walkF1' ? 1 : 0)

        // 3. 正向迈步 B (walkF2: 左脚前右脚后交替)
        Stack() {
          Image($r('app.media.char_walk_f2')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_walk_f2_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width(this.getCharHeightVp() * (134 / 260))
        .height('100%')
        .opacity(this.resSprite === 'walkF2' ? 1 : 0)

        // 4. 背向并步过渡 (walkB0)
        Stack() {
          Image($r('app.media.char_walk_b0')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_walk_b0_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width(this.getCharHeightVp() * (116 / 260))
        .height('100%')
        .opacity(this.resSprite === 'walkB0' ? 1 : 0)

        // 5. 背向迈步 A (walkB1: 左脚前右脚后)
        Stack() {
          Image($r('app.media.char_walk_b1')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_walk_b1_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width(this.getCharHeightVp() * (108 / 260))
        .height('100%')
        .opacity(this.resSprite === 'walkB1' ? 1 : 0)

        // 6. 背向迈步 B (walkB2: 右脚前左脚后交替)
        Stack() {
          Image($r('app.media.char_walk_b2')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_walk_b2_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width(this.getCharHeightVp() * (116 / 260))
        .height('100%')
        .opacity(this.resSprite === 'walkB2' ? 1 : 0)

        // 7. 沙发落座
        Stack() {
          Image($r('app.media.char_sit_sofa')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_sit_sofa_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width('100%')
        .height('100%')
        .opacity(this.resSprite === 'sitSofa' ? 1 : 0)

        // 8. 书房办公
        Stack() {
          Image($r('app.media.char_sit_desk')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_sit_desk_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width('100%')
        .height('100%')
        .opacity(this.resSprite === 'sitDesk' ? 1 : 0)

        // 9. 主卧躺平盖被安睡
        Stack() {
          Image($r('app.media.char_sleep_bed')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_sleep_bed_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width('100%')
        .height('100%')
        .opacity(this.resSprite === 'sleepBed' ? 1 : 0)

        // 10. 烟雾应急动作 A（持手机查告警 + 高举挥手扇烟）
        Stack() {
          Image($r('app.media.char_smoke1')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_smoke1_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width(this.getCharHeightVp() * (156 / 260))
        .height('100%')
        .opacity(this.resSprite === 'smoke1' ? 1 : 0)

        // 11. 烟雾应急动作 B（持手机查告警 + 挥手下扇）
        Stack() {
          Image($r('app.media.char_smoke2')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image($r('app.media.char_smoke2_dark')).width('100%').height('100%').objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
        }
        .width(this.getCharHeightVp() * (156 / 260))
        .height('100%')
        .opacity(this.resSprite === 'smoke2' ? 1 : 0)
      }
      .width(this.getCharWidthVp())
      .height(this.getCharHeightVp())
      .position({ x: this.getCharLeftVp(), y: this.getCharTopVp() })
      .scale({
        x: this.resFlipX ? -1 : 1,
        y: this.resSprite === 'sleepBed' ? this.bedBreathScale : 1
      })
      .rotate({ angle: this.resTiltDeg })
      .opacity(this.resAlpha)
      .hitTestBehavior(HitTestMode.None)

      // 拟人情绪微气泡（玄关换鞋/锁门/高温/舒适/烟雾）
      if (this.moodText.length > 0 && this.resAlpha > 0.25) {
        Text(this.moodText)
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.moodDanger ? '#FFFFFF' : (this.isDarkAmbient() ? '#F8FAFC' : '#1E293B'))
          .backgroundColor(this.moodDanger ? '#EBFF4D4F' : (this.isDarkAmbient() ? '#E61E293B' : '#F2FFFFFF'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(10)
          .border({ width: 1, color: this.moodDanger ? '#FCA5A5' : '#6694A3B8' })
          .position({
            x: this.mapX(this.resX) * this.stageW,
            y: Math.max(22, this.getCharTopVp() - 12)
          })
          .markAnchor({ x: '50%', y: '100%' })
          .hitTestBehavior(HitTestMode.None)
      }

      // 透明交互点击层（点击地板自由走动、点沙发/床/书桌互动、点落地窗直接开关窗帘）
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .onClick((event: ClickEvent) => {
          this.handleStageTap(event.x, event.y);
        })

      // 顶部极简环境微标
      Row() {
        Text(`${this.virtualTime} · ${Math.round(this.livingLux)}lx`)
          .fontSize(10.5)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F8FAFC')
          .backgroundColor('#990F172A')
          .padding({ left: 9, right: 9, top: 3.5, bottom: 3.5 })
          .borderRadius(12)
        Blank()
        Text(this.bedroomMotion >= 1 ? this.currentRoomLabel : '离家无人')
          .fontSize(10.5)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F8FAFC')
          .backgroundColor('#990F172A')
          .padding({ left: 9, right: 9, top: 3.5, bottom: 3.5 })
          .borderRadius(12)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 9 })
      .hitTestBehavior(HitTestMode.None)

      // 7 枚响应式独立 @Component 玻璃微标（状态变更 100% 实时同步刷新）
      FloorStatusPill({
        label: !this.studyLampOnline ? '书房灯离线' : (this.studyLampOn ? '💡 书房灯' : '书房灯 关'),
        leftPct: '18%',
        topPct: '21%',
        active: this.studyLampOn,
        darkAmbient: this.isDarkAmbient(),
        activeBg: '#F0FEF3C7',
        activeFg: '#92400E',
        onTap: () => { this.onToggleActuator('act_study_lamp'); }
      })

      FloorStatusPill({
        label: !this.livingAcOnline ? '空调离线' : (this.livingAcOn ? `❄ ${this.livingAcLevel}℃` : '空调 关'),
        leftPct: '46%',
        topPct: '22%',
        active: this.livingAcOn,
        darkAmbient: this.isDarkAmbient(),
        activeBg: '#EB1677FF',
        activeFg: '#FFFFFF',
        onTap: () => { this.onToggleActuator('act_living_ac'); }
      })

      FloorStatusPill({
        label: (this.balconySmoke >= 120 || this.sirenOn) ? `🔥 ${Math.round(this.balconySmoke)}ppm` : `阳台 ${Math.round(this.balconySmoke)}ppm`,
        leftPct: '82%',
        topPct: '27%',
        active: this.balconySmoke >= 120 || this.sirenOn,
        darkAmbient: this.isDarkAmbient(),
        activeBg: '#EBFF4D4F',
        activeFg: '#FFFFFF',
        onTap: () => { this.onSelectDevice('sensor_balcony_smoke'); }
      })

      FloorStatusPill({
        label: !this.livingLightOnline ? '客厅灯离线' : (this.livingLightOn ? '💡 客厅灯' : '客厅灯 关'),
        leftPct: '62%',
        topPct: '37%',
        active: this.livingLightOn,
        darkAmbient: this.isDarkAmbient(),
        activeBg: '#F0FEF3C7',
        activeFg: '#92400E',
        onTap: () => { this.onToggleActuator('act_living_light'); }
      })

      FloorStatusPill({
        label: !this.bedroomLightOnline ? '床头灯离线' : (this.bedroomLightOn ? '💡 床头灯' : '床头灯 关'),
        leftPct: '15%',
        topPct: '61%',
        active: this.bedroomLightOn,
        darkAmbient: this.isDarkAmbient(),
        activeBg: '#F0FEF3C7',
        activeFg: '#92400E',
        onTap: () => { this.onToggleActuator('act_bedroom_light'); }
      })

      FloorStatusPill({
        label: !this.purifierOnline ? '净化离线' : (this.purifierOn ? `🌀 净化 ${this.purifierLevel}%` : '净化 关'),
        leftPct: '37%',
        topPct: '84%',
        active: this.purifierOn,
        darkAmbient: this.isDarkAmbient(),
        activeBg: '#EB00B578',
        activeFg: '#FFFFFF',
        onTap: () => { this.onToggleActuator('act_bedroom_purifier'); }
      })

      FloorStatusPill({
        label: !this.entryLockOnline ? '门锁离线' : (this.entryLockOn ? '🔒 已锁' : '🔓 未锁'),
        leftPct: '85%',
        topPct: '65%',
        active: this.entryLockOnline,
        darkAmbient: this.isDarkAmbient(),
        activeBg: this.entryLockOn ? '#EB00B578' : '#EBFA8C16',
        activeFg: '#FFFFFF',
        onTap: () => { this.onToggleActuator('act_entry_lock'); }
      })
    }
    .width('100%')
    .aspectRatio(1.0)
    .clip(true)
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const w = Number(newArea.width);
      const h = Number(newArea.height);
      if (w > 0 && h > 0) {
        this.stageW = w;
        this.stageH = h;
      }
    })
  }
}
