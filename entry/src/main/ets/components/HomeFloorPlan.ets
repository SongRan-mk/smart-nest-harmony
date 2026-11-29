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

type SpriteKey = 'idle' | 'walkF1' | 'walkF2' | 'walkB1' | 'sitSofa' | 'sitDesk' | 'sleepBed';

const NODE_OUTSIDE: Point2D = { x: 0.762, y: 0.718 };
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

/**
 * 智巢 3D 立体精装全屋数字孪生沙盘组件（推门见厅版）
 * 底层：日/夜双版 3D 精装户型硬件淡入淡出
 * 中层：ArkUI Canvas 实时渲染暖光照明、空调冷风、电动窗帘、阳台烟雾、净化器波纹与地面投影
 * 上层：同源 3D 渲染级拟人住户（支持四向迈步、沙发小憩、书桌办公、主卧躺平盖被与情绪气泡）+ 悬浮玻璃微标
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

  // 舞台尺寸（vp）
  @State stageW: number = 340;
  @State stageH: number = 254;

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

  private acParticles: AcParticle[] = [];
  private smokeParticles: SmokeParticle[] = [];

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

    // 响应来自 Store（情景切换、突发演练、24h剧场）的住户目标指令
    const cmd = this.store.getResidentCommand();
    if (this.lastCmdSeq !== -1 && cmd.seq !== this.lastCmdSeq) {
      this.lastCmdSeq = cmd.seq;
      const anchor = this.getDefaultAnchor(cmd.room, cmd.pose);
      this.pendingLightsOff = (cmd.pose === 'sleeping_bed' && this.isDarkAmbient());
      this.routeResidentTo(cmd.room, anchor.x, anchor.y, cmd.pose);
    }
  }

  private getDefaultAnchor(room: ResidentRoom, pose: ResidentPose): Point2D {
    if (room === 'outside' || pose === 'away') {
      return NODE_OUTSIDE;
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

  private routeResidentTo(destRoom: ResidentRoom, destX: number, destY: number, arrivalPose: ResidentPose): void {
    const curRoom = this.resRoom;
    this.targetRoom = destRoom;
    this.arrivalPose = arrivalPose;
    this.currentRoomLabel = this.getRoomLabel(destRoom);

    if (destRoom !== 'outside' && curRoom === 'outside' && this.resAlpha < 0.25) {
      this.resX = NODE_OUTSIDE.x;
      this.resY = NODE_OUTSIDE.y;
    }

    const pts: Point2D[] = [];
    if (this.resPose === 'sitting_sofa') {
      pts.push(NODE_SOFA_APP);
    } else if (this.resPose === 'sleeping_bed') {
      pts.push(NODE_BED_SIDE);
    } else if (this.resPose === 'sitting_desk') {
      pts.push(NODE_STUDY_FLOOR);
    }

    if (curRoom !== destRoom) {
      if (curRoom === 'study') {
        pts.push(NODE_DOOR_STUDY, NODE_LIVING_UP, NODE_LIVING_HUB);
      } else if (curRoom === 'bedroom') {
        pts.push(NODE_BED_SIDE, NODE_DOOR_BED, NODE_LIVING_HUB);
      } else if (curRoom === 'balcony') {
        pts.push(NODE_BALC_DOOR, NODE_LIVING_HUB);
      } else if (curRoom === 'outside') {
        pts.push(NODE_ENTRY_IN, NODE_LIVING_HUB);
      } else if (curRoom === 'living' && destRoom === 'study') {
        pts.push(NODE_LIVING_UP);
      }

      if (destRoom === 'outside') {
        pts.push(NODE_ENTRY_IN, NODE_OUTSIDE);
      } else if (destRoom === 'study') {
        if (curRoom !== 'living') {
          pts.push(NODE_LIVING_UP);
        }
        pts.push(NODE_DOOR_STUDY);
        if (arrivalPose === 'sitting_desk') {
          pts.push(NODE_STUDY_FLOOR, NODE_DESK_CHAIR);
        } else {
          pts.push({ x: destX, y: destY });
        }
      } else if (destRoom === 'bedroom') {
        pts.push(NODE_DOOR_BED);
        if (arrivalPose === 'sleeping_bed') {
          pts.push(NODE_BED_SIDE, NODE_BED_LIE);
        } else {
          pts.push({ x: destX, y: destY });
        }
      } else if (destRoom === 'balcony') {
        pts.push(NODE_BALC_DOOR, { x: destX, y: destY });
      } else {
        if (arrivalPose === 'sitting_sofa') {
          pts.push(NODE_SOFA_APP, NODE_SOFA_SEAT);
        } else {
          pts.push({ x: destX, y: destY });
        }
      }
    } else {
      if (arrivalPose === 'sleeping_bed') {
        pts.push(NODE_BED_SIDE, NODE_BED_LIE);
      } else if (arrivalPose === 'sitting_sofa') {
        pts.push(NODE_SOFA_APP, NODE_SOFA_SEAT);
      } else if (arrivalPose === 'sitting_desk') {
        pts.push(NODE_STUDY_FLOOR, NODE_DESK_CHAIR);
      } else {
        pts.push({ x: destX, y: destY });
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

    const facingBack = this.dirY < -0.15;
    if (!moving) {
      this.resSprite = facingBack ? 'walkB1' : 'idle';
      this.resFlipX = facingBack ? (this.dirX > 0) : (this.dirX < 0);
      this.resTiltDeg = 0;
      this.resBobVp = Math.sin(this.animTime * 2.0) * 0.5;
      return;
    }

    const stepIdx = Math.floor((this.walkPhase / Math.PI) * 2) % 4;
    this.resBobVp = Math.abs(Math.sin(this.walkPhase)) * 2.4;
    if (facingBack) {
      this.resSprite = 'walkB1';
      this.resFlipX = this.dirX > 0;
      this.resTiltDeg = Math.sin(this.walkPhase) * 2.6;
    } else {
      this.resSprite = (stepIdx === 1) ? 'walkF1' : ((stepIdx === 3) ? 'walkF2' : 'idle');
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

    // 实时同步持续告警微气泡
    if (this.balconySmoke >= 120 || this.sirenOn) {
      this.moodText = '😷 阳台有烟!';
      this.moodDanger = true;
      this.moodTimer = 0.5;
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
      const speed = 0.0068;

      if (dist > 0.001) {
        this.dirX = dx / dist;
        this.dirY = dy / dist;
      }

      if (dist <= speed) {
        this.resX = next.x;
        this.resY = next.y;
        this.waypoints.shift();

        // 玄关鞋柜旁拟人微停顿：进门换鞋 / 出门反锁
        const atEntry = Math.hypot(this.resX - NODE_ENTRY_IN.x, this.resY - NODE_ENTRY_IN.y) < 0.016;
        if (atEntry && this.waypoints.length > 0) {
          this.pauseTimer = 0.48;
          this.showMood(this.targetRoom === 'outside' ? '🔒 锁门出发' : '👟 换鞋回家', false, 1.5);
        }

        if (this.waypoints.length === 0) {
          this.resRoom = this.targetRoom;
          this.resPose = this.arrivalPose;
          if (this.resPose === 'sleeping_bed' && this.pendingLightsOff) {
            this.pendingLightsOff = false;
            this.onSleepLightsOff();
          }
        }
      } else {
        this.resX += (dx / dist) * speed;
        this.resY += (dy / dist) * speed;
        this.walkPhase += 0.28;
        isMoving = true;
      }
    }

    const targetAlpha = (this.resPose === 'away' && this.waypoints.length === 0) ? 0 : 1;
    this.resAlpha += (targetAlpha - this.resAlpha) * 0.16;

    this.refreshSpriteState(isMoving);

    if (this.canvasReady) {
      this.drawVfxCanvas();
    }
  }

  private getDaySpriteResource(): Resource {
    switch (this.resSprite) {
      case 'walkF1': return $r('app.media.char_walk_f1');
      case 'walkF2': return $r('app.media.char_walk_f2');
      case 'walkB1': return $r('app.media.char_walk_b1');
      case 'sitSofa': return $r('app.media.char_sit_sofa');
      case 'sitDesk': return $r('app.media.char_sit_desk');
      case 'sleepBed': return $r('app.media.char_sleep_bed');
      default: return $r('app.media.char_idle');
    }
  }

  private getDarkSpriteResource(): Resource {
    switch (this.resSprite) {
      case 'walkF1': return $r('app.media.char_walk_f1_dark');
      case 'walkF2': return $r('app.media.char_walk_f2_dark');
      case 'walkB1': return $r('app.media.char_walk_b1_dark');
      case 'sitSofa': return $r('app.media.char_sit_sofa_dark');
      case 'sitDesk': return $r('app.media.char_sit_desk_dark');
      case 'sleepBed': return $r('app.media.char_sleep_bed_dark');
      default: return $r('app.media.char_idle_dark');
    }
  }

  private getCharWidthVp(): number {
    const h = this.getCharHeightVp();
    switch (this.resSprite) {
      case 'sleepBed': return this.stageW * 0.22;
      case 'sitDesk': return h * (156 / 260);
      case 'sitSofa': return h * (130 / 260);
      case 'walkF1': return h * (117 / 260);
      case 'walkF2': return h * (116 / 260);
      case 'walkB1': return h * (108 / 260);
      default: return h * (79 / 260);
    }
  }

  private getCharHeightVp(): number {
    if (this.resSprite === 'sleepBed') {
      return this.stageW * 0.22 * (200 / 240);
    }
    if (this.resSprite === 'sitSofa') {
      return this.stageH * 0.175;
    }
    if (this.resSprite === 'sitDesk') {
      return this.stageH * 0.168;
    }
    return this.stageH * 0.195;
  }

  private getCharLeftVp(): number {
    const w = this.getCharWidthVp();
    if (this.resSprite === 'sleepBed') {
      // 精灵内部枕头中心位于 (76/240, 66/200)
      return this.resX * this.stageW - w * (76 / 240);
    }
    const xOff = this.resSprite === 'sitSofa' ? 3 : (this.resSprite === 'sitDesk' ? -1 : 0);
    return this.resX * this.stageW + xOff - w / 2;
  }

  private getCharTopVp(): number {
    const h = this.getCharHeightVp();
    if (this.resSprite === 'sleepBed') {
      return this.resY * this.stageH - h * (66 / 200);
    }
    const yOff = this.resSprite === 'sitSofa' ? 12 : (this.resSprite === 'sitDesk' ? 10 : 2);
    return this.resY * this.stageH + yOff - h - this.resBobVp;
  }

  private clampVal(v: number, lo: number, hi: number): number {
    return Math.max(lo, Math.min(hi, v));
  }

  /**
   * 处理用户在 3D 沙盘上的直接点击：
   * 1. 点击客厅通阳台落地窗/窗帘 → 直接切换电动窗帘开合
   * 2. 点击大床 / 沙发 / 书房电脑桌 → 走过去执行卧床安睡 / 沙发小憩 / 书桌办公姿态
   * 3. 点击任意房间空地板 → 点哪走哪（若当前处于离家状态，先从防盗门推门入厅换鞋，并触发规则引擎！）
   */
  private handleStageTap(tapX: number, tapY: number): void {
    if (this.stageW <= 0 || this.stageH <= 0) {
      return;
    }
    const nx = tapX / this.stageW;
    const ny = tapY / this.stageH;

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
    const gx = nx * w;
    const gy = ny * h;
    const rad = rx * w;
    const grad = this.ctx.createRadialGradient(gx, gy, 2, gx, gy, rad);
    grad.addColorStop(0, `rgba(255, 224, 130, ${intensity})`);
    grad.addColorStop(0.55, `rgba(255, 196, 77, ${intensity * 0.42})`);
    grad.addColorStop(1, 'rgba(255, 196, 77, 0)');
    this.ctx.fillStyle = grad;
    this.ctx.beginPath();
    this.ctx.ellipse(gx, gy, rx * w, ry * h, 0, 0, Math.PI * 2);
    this.ctx.fill();
  }

  private drawVfxCanvas(): void {
    const w = this.ctx.width;
    const h = this.ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }

    this.ctx.clearRect(0, 0, w, h);
    const s = w / 460;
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
        const x1 = (0.590 + (0.726 - 0.590) * f1) * w;
        const y1 = (0.232 + (0.340 - 0.232) * f1) * h;
        const x2 = (0.590 + (0.726 - 0.590) * f2) * w;
        const y2 = (0.232 + (0.340 - 0.232) * f2) * h;
        const x3 = (0.590 + (0.726 - 0.590) * f2) * w;
        const y3 = (0.405 + (0.505 - 0.405) * f2) * h;
        const x4 = (0.590 + (0.726 - 0.590) * f1) * w;
        const y4 = (0.405 + (0.505 - 0.405) * f1) * h;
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
      const ox = 0.496 * w;
      const oy = 0.286 * h;
      this.ctx.beginPath();
      this.ctx.arc(0.518 * w, 0.268 * h, 2.4 * s, 0, Math.PI * 2);
      this.ctx.fillStyle = '#38BDF8';
      this.ctx.fill();

      for (let i = 0; i < this.acParticles.length; i++) {
        const p = this.acParticles[i];
        const prog = (p.p + this.animTime * 0.48) % 1;
        const px = ox + prog * 0.125 * w + p.lane * 8 * s * (0.4 + prog);
        const py = oy + prog * 0.145 * h + Math.sin(prog * 6 + p.lane) * 3.5 * s;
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
      const px = 0.371 * w;
      const py = 0.765 * h;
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
      const bx = 0.76 * w;
      const by = 0.39 * h;
      const flash = 0.5 + 0.5 * Math.sin(this.animTime * 6.5);

      if (this.balconySmoke >= 120 || this.sirenOn) {
        const bg = this.ctx.createRadialGradient(bx, by, 4, bx, by, 0.14 * w);
        bg.addColorStop(0, `rgba(239, 68, 68, ${(0.24 + flash * 0.22) * intensity})`);
        bg.addColorStop(1, 'rgba(239, 68, 68, 0)');
        this.ctx.fillStyle = bg;
        this.ctx.beginPath();
        this.ctx.ellipse(bx, by, 0.14 * w, 0.10 * h, 0, 0, Math.PI * 2);
        this.ctx.fill();

        const ax = 0.715 * w;
        const ay = 0.295 * h;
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
          const sx = (0.765 + p.dx * 0.08 + Math.sin(prog * 5 + p.dx * 4) * 0.014) * w;
          const sy = (0.42 - prog * 0.19) * h;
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
    const lx = 0.736 * w;
    const ly = 0.642 * h;
    this.ctx.beginPath();
    this.ctx.arc(lx, ly, 4.0 * s, 0, Math.PI * 2);
    this.ctx.fillStyle = !this.entryLockOnline ? '#94A3B8' : (this.entryLockOn ? '#10B981' : '#F97316');
    this.ctx.fill();
    this.ctx.strokeStyle = '#FFFFFF';
    this.ctx.lineWidth = 1.2 * s;
    this.ctx.stroke();

    // 7. 自由点走落点波纹
    if (this.clickMarkerLife > 0.02) {
      const mx = this.clickMarkerX * w;
      const my = this.clickMarkerY * h;
      const ring = 1 - this.clickMarkerLife;
      this.ctx.beginPath();
      this.ctx.ellipse(mx, my, (6 + ring * 16) * s, (3.2 + ring * 8.5) * s, 0, 0, Math.PI * 2);
      this.ctx.strokeStyle = `rgba(56, 189, 248, ${this.clickMarkerLife * 0.9})`;
      this.ctx.lineWidth = 1.8 * s;
      this.ctx.stroke();
    }

    // 8. 住户脚底柔和阴影 + 红外感知微环（或睡眠 zZ 气泡）
    if (this.resAlpha > 0.05) {
      const rx = this.resX * w;
      const ry = this.resY * h;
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
        this.ctx.beginPath();
        this.ctx.ellipse(rx, ry + 1 * s, (8 + pulse * 11) * s, (4.2 + pulse * 6) * s, 0, 0, Math.PI * 2);
        this.ctx.strokeStyle = `rgba(16, 185, 129, ${(1 - pulse) * 0.38 * this.resAlpha})`;
        this.ctx.lineWidth = 1.15 * s;
        this.ctx.stroke();

        this.ctx.beginPath();
        this.ctx.ellipse(rx + 1.5 * s, ry + 1.5 * s, 10.5 * s, 5.0 * s, 0, 0, Math.PI * 2);
        this.ctx.fillStyle = dark ? `rgba(0,0,0,${0.48 * this.resAlpha})` : `rgba(15,23,42,${0.22 * this.resAlpha})`;
        this.ctx.fill();
      }
    }
  }

  @Builder
  private FloatingPill(label: string, leftPct: string, topPct: string, active: boolean, activeBg: string, activeFg: string, onTap: () => void) {
    Text(label)
      .fontSize(9.5)
      .fontWeight(FontWeight.Bold)
      .fontColor(active ? activeFg : (this.isDarkAmbient() ? '#E2E8F0' : '#334155'))
      .backgroundColor(active ? activeBg : (this.isDarkAmbient() ? '#CC0F172A' : '#E0FFFFFF'))
      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
      .borderRadius(12)
      .border({
        width: 1,
        color: active ? '#66FFFFFF' : '#6694A3B8'
      })
      .shadow({ radius: 5, color: '#220F172A', offsetX: 0, offsetY: 2 })
      .position({ x: leftPct, y: topPct })
      .markAnchor({ x: '50%', y: '50%' })
      .onClick(() => {
        onTap();
      })
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 底层 1：3D 日间精装户型渲染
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

      // 角色层：同源 3D 渲染级拟人住户（日/夜双图叠加硬件加速，零白边）
      if (this.resAlpha > 0.02) {
        Stack() {
          Image(this.getDaySpriteResource())
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
          Image(this.getDarkSpriteResource())
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .opacity(this.getDarkSpriteOpacity())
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
      }

      // 拟人情绪微气泡（玄关换鞋/锁门/高温/舒适/烟雾）
      if (this.moodText.length > 0 && this.resAlpha > 0.25) {
        Text(this.moodText)
          .fontSize(9.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.moodDanger ? '#FFFFFF' : (this.isDarkAmbient() ? '#F8FAFC' : '#1E293B'))
          .backgroundColor(this.moodDanger ? '#EBFF4D4F' : (this.isDarkAmbient() ? '#E61E293B' : '#F2FFFFFF'))
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(10)
          .border({ width: 1, color: this.moodDanger ? '#FCA5A5' : '#6694A3B8' })
          .position({
            x: this.resX * this.stageW,
            y: Math.max(18, this.getCharTopVp() - 12)
          })
          .markAnchor({ x: '50%', y: '100%' })
          .hitTestBehavior(HitTestMode.None)
      }

      // 透明交互点击层（支持点击地板自由走动、点沙发/床/书桌互动、点落地窗直接开关窗帘）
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
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F8FAFC')
          .backgroundColor('#990F172A')
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(12)
        Blank()
        Text(this.bedroomMotion >= 1 ? this.currentRoomLabel : '离家无人')
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F8FAFC')
          .backgroundColor('#990F172A')
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(12)
      }
      .width('100%')
      .padding({ left: 9, right: 9, top: 8 })
      .hitTestBehavior(HitTestMode.None)

      // 7 枚极简悬浮玻璃设备控制点（精准错开家具与人物头顶）
      this.FloatingPill(
        !this.studyLampOnline ? '书房灯离线' : (this.studyLampOn ? '💡 书房灯' : '书房灯 关'),
        '21%', '19%', this.studyLampOn, '#F0FEF3C7', '#92400E',
        () => { this.onToggleActuator('act_study_lamp'); }
      )

      this.FloatingPill(
        !this.livingAcOnline ? '空调离线' : (this.livingAcOn ? `❄ ${this.livingAcLevel}℃` : '空调 关'),
        '48%', '19%', this.livingAcOn, '#EB1677FF', '#FFFFFF',
        () => { this.onToggleActuator('act_living_ac'); }
      )

      this.FloatingPill(
        (this.balconySmoke >= 120 || this.sirenOn) ? `🔥 ${Math.round(this.balconySmoke)}ppm` : `阳台 ${Math.round(this.balconySmoke)}ppm`,
        '80%', '24%', this.balconySmoke >= 120 || this.sirenOn, '#EBFF4D4F', '#FFFFFF',
        () => { this.onSelectDevice('sensor_balcony_smoke'); }
      )

      this.FloatingPill(
        !this.livingLightOnline ? '客厅灯离线' : (this.livingLightOn ? '💡 客厅灯' : '客厅灯 关'),
        '62%', '35%', this.livingLightOn, '#F0FEF3C7', '#92400E',
        () => { this.onToggleActuator('act_living_light'); }
      )

      this.FloatingPill(
        !this.bedroomLightOnline ? '床头灯离线' : (this.bedroomLightOn ? '💡 床头灯' : '床头灯 关'),
        '16%', '63%', this.bedroomLightOn, '#F0FEF3C7', '#92400E',
        () => { this.onToggleActuator('act_bedroom_light'); }
      )

      this.FloatingPill(
        !this.purifierOnline ? '净化离线' : (this.purifierOn ? `🌀 净化 ${this.purifierLevel}%` : '净化 关'),
        '41%', '87%', this.purifierOn, '#EB00B578', '#FFFFFF',
        () => { this.onToggleActuator('act_bedroom_purifier'); }
      )

      this.FloatingPill(
        !this.entryLockOnline ? '门锁离线' : (this.entryLockOn ? '🔒 已锁' : '🔓 未锁'),
        '85%', '67%', this.entryLockOnline, this.entryLockOn ? '#EB00B578' : '#EBFA8C16', '#FFFFFF',
        () => { this.onToggleActuator('act_entry_lock'); }
      )
    }
    .width('100%')
    .aspectRatio(1200 / 896)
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
