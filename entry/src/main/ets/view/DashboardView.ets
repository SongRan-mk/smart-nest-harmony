import { DeviceCard } from '../components/DeviceCard';
import { HomeFloorPlan } from '../components/HomeFloorPlan';
import { ActuatorDevice, BaseDevice, SensorDevice } from '../model/DeviceModels';
import { DeviceDetailParam, ROUTE_DEVICE_DETAIL } from '../model/NavTypes';
import { RoomId, RoomInfo } from '../model/Types';
import { SmartHomeStore, STORE_REVISION_KEY } from '../service/SmartHomeStore';

interface TheaterStepChip {
  idx: number;
  label: string;
}

/**
 * 响应式 5 合 1 环境传感胶囊项（独立 @Component + @Prop，确保读数实时联动刷新）
 */
@Component
struct SensorMiniItem {
  @Prop label: string = '';
  @Prop valText: string = '--';
  @Prop isAlert: boolean = false;
  @Prop isHighlightOk: boolean = false;
  onTap: () => void = () => {};

  build() {
    Column({ space: 2 }) {
      Text(this.label)
        .fontSize(9.5)
        .fontWeight(FontWeight.Medium)
        .fontColor('#64748B')
      Text(this.valText)
        .fontSize(11.5)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.isAlert ? '#CF1322' : (this.isHighlightOk ? '#00A870' : '#0F172A'))
        .maxLines(1)
    }
    .layoutWeight(1)
    .padding({ top: 6, bottom: 6, left: 2, right: 2 })
    .borderRadius(10)
    .backgroundColor(this.isAlert ? '#FFF1F0' : '#F8FAFC')
    .border({ width: 1, color: this.isAlert ? '#FFA39E' : '#00000000' })
    .onClick(() => {
      this.onTap();
    })
  }
}

/**
 * 智居看板视图（首屏大尺寸 3D 精装沙盘 + 随机 24h 六幕剧场 + 快捷情景 + 5合1传感微栏；下滑展示8台极简家电磁贴）
 */
@Component
export struct DashboardView {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(STORE_REVISION_KEY) @Watch('syncFromStore') revision: number = 0;
  @State selectedRoom: RoomId = RoomId.ALL;

  @State persistenceStatus: string = '本地首选项已同步';
  @State alertCount: number = 0;
  @State primaryTempValue: number = 24.8;
  @State primaryTempText: string = '24.8℃';
  @State primaryHumiText: string = '52%';
  @State primaryLuxText: string = '480lx';
  @State primarySmokeValue: number = 16;
  @State primarySmokeText: string = '16ppm';
  @State totalWatts: number = 41;
  @State activeSceneId: string = '';
  @State homeOccupied: boolean = true;

  @State theaterRunning: boolean = false;
  @State theaterCompleted: boolean = false;
  @State theaterMitigating: boolean = false;
  @State theaterStage: number = 0;
  @State weatherName: string = '晴热午后 · 晚间炊烟';
  @State tickerText: string = '推门直入大客厅 · 点击地板自由走动，点家具/窗帘互动';

  @State activeActuatorCount: number = 3;
  @State totalActuatorCount: number = 8;
  @State filteredActuators: ActuatorDevice[] = [];

  private store: SmartHomeStore = SmartHomeStore.getInstance();
  private theaterChips: TheaterStepChip[] = [
    { idx: 1, label: '08晨醒' },
    { idx: 2, label: '10离家' },
    { idx: 3, label: '14午归' },
    { idx: 4, label: '19办公' },
    { idx: 5, label: '21晚间' },
    { idx: 6, label: '22睡眠' }
  ];

  aboutToAppear(): void {
    this.syncFromStore();
  }

  private readSensorNum(id: string, fallback: number): number {
    const dev = this.store.getDeviceById(id);
    if (dev instanceof SensorDevice && dev.online) {
      return dev.value;
    }
    return fallback;
  }

  private readSensorText(id: string): string {
    const dev = this.store.getDeviceById(id);
    return dev ? dev.getPrimaryValueText() : '--';
  }

  private rebuildActuatorList(): void {
    const allDevs: BaseDevice[] = this.store.getDevices(RoomId.ALL);
    let onCnt = 0;
    let totalCnt = 0;
    const filtered: ActuatorDevice[] = [];
    for (let i = 0; i < allDevs.length; i++) {
      const dev = allDevs[i];
      if (dev instanceof ActuatorDevice) {
        totalCnt += 1;
        if (dev.online && dev.powerOn) {
          onCnt += 1;
        }
        if (this.selectedRoom === RoomId.ALL || dev.roomId === this.selectedRoom) {
          filtered.push(dev);
        }
      }
    }
    this.activeActuatorCount = onCnt;
    this.totalActuatorCount = totalCnt;
    this.filteredActuators = filtered;
  }

  syncFromStore(): void {
    this.persistenceStatus = this.store.getPersistenceStatusText();
    this.alertCount = this.store.getActiveAlertCount();
    this.primaryTempValue = this.readSensorNum('sensor_living_temp', 24.8);
    this.primaryTempText = this.readSensorText('sensor_living_temp');
    this.primaryHumiText = this.readSensorText('sensor_living_humi');
    this.primaryLuxText = this.readSensorText('sensor_living_light');
    this.primarySmokeValue = this.readSensorNum('sensor_balcony_smoke', 16);
    this.primarySmokeText = this.readSensorText('sensor_balcony_smoke');
    this.totalWatts = this.store.getTotalWatts();
    this.activeSceneId = this.store.getActiveSceneId();
    this.homeOccupied = this.store.isHomeOccupied();

    const tStatus = this.store.getDayTheaterStatus();
    this.theaterRunning = tStatus.running;
    this.theaterCompleted = tStatus.completed;
    this.theaterMitigating = tStatus.mitigating;
    this.theaterStage = tStatus.stageIndex;
    this.weatherName = tStatus.weatherName;
    if (tStatus.butlerHeadline.length > 0) {
      this.tickerText = tStatus.butlerHeadline;
    }

    this.rebuildActuatorList();
  }

  private showTip(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: msg,
        duration: 1800
      });
    } catch (_err) {
      // ignore
    }
  }

  private openDeviceDetail(deviceId: string): void {
    const param: DeviceDetailParam = { deviceId: deviceId };
    this.pageStack.pushPathByName(ROUTE_DEVICE_DETAIL, param);
  }

  private getTickerBadgeText(): string {
    if (this.theaterMitigating) {
      return '消警等待中';
    }
    if (this.theaterRunning) {
      return '24h 演播中';
    }
    if (this.theaterCompleted) {
      return '熄灯安睡';
    }
    if (this.alertCount > 0) {
      return `告警 ${this.alertCount}`;
    }
    return this.homeOccupied ? '居家守卫' : '离家布防';
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // 1. 极简顶栏（首屏最大空间让位给放大后的 3D 沙盘）
        Row() {
          Column({ space: 1 }) {
            Text('智巢中枢')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor('#0F172A')
            Text(`● ${this.persistenceStatus}`)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#00A870')
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          Row({ space: 5 }) {
            Text(this.primaryTempText)
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.primaryTempValue > 28 ? '#FFFFFF' : '#334155')
              .backgroundColor(this.primaryTempValue > 28 ? '#FF4D4F' : '#FFFFFF')
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(12)

            Text(`${this.totalWatts}W`)
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor('#334155')
              .backgroundColor('#FFFFFF')
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(12)

            if (this.alertCount > 0) {
              Text(`告警 ${this.alertCount}`)
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .backgroundColor('#FF4D4F')
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(12)
            } else {
              Text(this.homeOccupied ? '有人' : '无人')
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.homeOccupied ? '#00A870' : '#64748B')
                .backgroundColor(this.homeOccupied ? '#E6FFFB' : '#EDF2F7')
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(12)
            }
          }
        }
        .width('100%')
        .padding({ left: 2, right: 2, top: 4 })

        // 1.5 紧急告警一键解除条（仅在告警时浮现）
        if (this.alertCount > 0) {
          Row({ space: 8 }) {
            Text(`🚨 ${this.alertCount} 项环境/安防异常告警处置中`)
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor('#CF1322')
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Button('一键解除')
              .type(ButtonType.Capsule)
              .height(26)
              .fontSize(11)
              .backgroundColor('#FF4D4F')
              .fontColor('#FFFFFF')
              .onClick(() => {
                this.showTip(this.store.dismissAllAlerts());
              })
          }
          .width('100%')
          .padding({ left: 12, right: 10, top: 8, bottom: 8 })
          .backgroundColor('#FFF1F0')
          .borderRadius(13)
          .border({ width: 1, color: '#FFA39E' })
        }

        // 2. 放大版 C 位 3D 精装立体沙盘 + 单行状态字幕 + 随机气象 24h 六幕播放条
        Column() {
          HomeFloorPlan({
            revision: this.revision,
            onSelectDevice: (id: string) => {
              this.openDeviceDetail(id);
            },
            onToggleActuator: (id: string) => {
              const ok = this.store.toggleActuatorPower(id);
              const dev = this.store.getDeviceById(id);
              if (!ok) {
                this.showTip('设备离线或不可控，操作已拦截');
              } else if (dev) {
                this.showTip(`${dev.name}：${dev.getSummaryText()}`);
              }
            },
            onToggleCurtain: () => {
              this.showTip(this.store.toggleCurtainDirect());
            },
            onResidentEnterHome: (roomLabel: string) => {
              const tip = this.store.notifyResidentEnteredHome(roomLabel);
              this.tickerText = tip;
              this.showTip(tip);
            },
            onSleepLightsOff: () => {
              const tip = this.store.completeSleepAutoLightsOff();
              this.showTip(tip);
            },
            onLocalTip: (msg: string) => {
              this.tickerText = msg;
            }
          })

          // 独立极简单行状态条
          Row({ space: 8 }) {
            Text(this.tickerText)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor((this.alertCount > 0 || this.theaterMitigating) ? '#CF1322' : '#334155')
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Text(this.getTickerBadgeText())
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor((this.alertCount > 0 || this.theaterMitigating) ? '#FFFFFF' : '#0369A1')
              .backgroundColor((this.alertCount > 0 || this.theaterMitigating) ? '#FF4D4F' : '#E0F2FE')
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .borderRadius(10)
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 7, bottom: 7 })
          .backgroundColor((this.alertCount > 0 || this.theaterMitigating) ? '#FFF1F0' : '#F8FAFC')
          .border({
            width: { top: 1, bottom: 1 },
            color: (this.alertCount > 0 || this.theaterMitigating) ? '#FFCCC7' : '#EEF2F7'
          })

          // 紧凑 24h 动态随机气象播放条
          Column({ space: 6 }) {
            Row() {
              Text(`气象：${this.weatherName}`)
                .fontSize(10.5)
                .fontWeight(FontWeight.Bold)
                .fontColor('#4F46E5')
                .backgroundColor('#EEF2FF')
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(10)

              Blank()

              Text('🎲 随机换一天')
                .fontSize(10.5)
                .fontWeight(FontWeight.Medium)
                .fontColor('#334155')
                .backgroundColor('#F8FAFC')
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(10)
                .border({ width: 1, color: '#CBD5E1' })
                .onClick(() => {
                  const st = this.store.rerollTheaterWeather(true);
                  this.showTip(`已切换随机气象：${st.weatherName}`);
                })
            }
            .width('100%')

            Row({ space: 4 }) {
              Button(this.theaterRunning ? '⏸ 暂停' : '▶ 24h')
                .type(ButtonType.Capsule)
                .height(27)
                .fontSize(10.5)
                .fontWeight(FontWeight.Bold)
                .padding({ left: 9, right: 9 })
                .backgroundColor(this.theaterRunning ? '#FA8C16' : '#722ED1')
                .fontColor('#FFFFFF')
                .onClick(() => {
                  if (this.theaterRunning) {
                    this.store.stopDayTheater();
                    this.showTip('已暂停 24h 演播');
                  } else {
                    const st = this.store.startDayTheater(true);
                    this.showTip(`开启随机气象 24h：${st.weatherName}`);
                  }
                })

              ForEach(this.theaterChips, (chip: TheaterStepChip) => {
                Text(chip.label)
                  .fontSize(9.5)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .fontWeight(this.theaterStage === chip.idx ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(this.theaterStage === chip.idx
                    ? '#FFFFFF'
                    : (this.theaterStage > chip.idx ? '#00A870' : '#64748B'))
                  .backgroundColor(this.theaterStage === chip.idx
                    ? (chip.idx === 5 && this.alertCount > 0 ? '#FF4D4F' : (chip.idx === 6 ? '#312E81' : '#722ED1'))
                    : (this.theaterStage > chip.idx ? '#E6FFFB' : '#F1F5F9'))
                  .padding({ top: 6, bottom: 6 })
                  .borderRadius(8)
                  .onClick(() => {
                    const st = this.store.jumpToTheaterStage(chip.idx);
                    this.showTip(st.butlerHeadline);
                  })
              }, (chip: TheaterStepChip) => `${chip.idx}_${this.theaterStage}_${this.alertCount}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 8, bottom: 10 })
          .backgroundColor('#FFFFFF')
        }
        .width('100%')
        .borderRadius(20)
        .clip(true)
        .backgroundColor('#FFFFFF')
        .shadow({ radius: 10, color: '#120F172A', offsetX: 0, offsetY: 3 })

        // 3. 单排快捷情景 + 突发烟雾演练
        Row({ space: 6 }) {
          Button('🏠 回家')
            .type(ButtonType.Normal)
            .layoutWeight(1)
            .height(35)
            .borderRadius(12)
            .fontSize(11.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.activeSceneId === 'scene_home' ? '#FFFFFF' : '#1E293B')
            .backgroundColor(this.activeSceneId === 'scene_home' ? '#1677FF' : '#FFFFFF')
            .border({ width: 1, color: this.activeSceneId === 'scene_home' ? '#1677FF' : '#E2E8F0' })
            .onClick(() => {
              this.showTip(this.store.applyScene('scene_home'));
            })

          Button('🌙 睡眠')
            .type(ButtonType.Normal)
            .layoutWeight(1)
            .height(35)
            .borderRadius(12)
            .fontSize(11.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.activeSceneId === 'scene_sleep' ? '#FFFFFF' : '#1E293B')
            .backgroundColor(this.activeSceneId === 'scene_sleep' ? '#312E81' : '#FFFFFF')
            .border({ width: 1, color: this.activeSceneId === 'scene_sleep' ? '#312E81' : '#E2E8F0' })
            .onClick(() => {
              this.showTip(this.store.applyScene('scene_sleep'));
            })

          Button('🛡 离家')
            .type(ButtonType.Normal)
            .layoutWeight(1)
            .height(35)
            .borderRadius(12)
            .fontSize(11.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.activeSceneId === 'scene_away' ? '#FFFFFF' : '#1E293B')
            .backgroundColor(this.activeSceneId === 'scene_away' ? '#00B578' : '#FFFFFF')
            .border({ width: 1, color: this.activeSceneId === 'scene_away' ? '#00B578' : '#E2E8F0' })
            .onClick(() => {
              this.showTip(this.store.applyScene('scene_away'));
            })

          Button('🔥 烟雾')
            .type(ButtonType.Normal)
            .layoutWeight(1)
            .height(35)
            .borderRadius(12)
            .fontSize(11.5)
            .fontWeight(FontWeight.Bold)
            .fontColor('#CF1322')
            .backgroundColor('#FFF1F0')
            .border({ width: 1, color: '#FFA39E' })
            .onClick(() => {
              this.showTip(this.store.triggerDrill('smoke'));
            })
        }
        .width('100%')

        // 4. 5 合 1 响应式环境传感微胶囊栏（首屏底部收尾，点击任意胶囊直达详情调参页）
        Row({ space: 5 }) {
          SensorMiniItem({
            label: '室温',
            valText: this.primaryTempText,
            isAlert: this.primaryTempValue > 28,
            isHighlightOk: false,
            onTap: () => { this.openDeviceDetail('sensor_living_temp'); }
          })
          SensorMiniItem({
            label: '湿度',
            valText: this.primaryHumiText,
            isAlert: false,
            isHighlightOk: false,
            onTap: () => { this.openDeviceDetail('sensor_living_humi'); }
          })
          SensorMiniItem({
            label: '光照',
            valText: this.primaryLuxText,
            isAlert: false,
            isHighlightOk: false,
            onTap: () => { this.openDeviceDetail('sensor_living_light'); }
          })
          SensorMiniItem({
            label: '在位',
            valText: this.homeOccupied ? '有人' : '无人',
            isAlert: false,
            isHighlightOk: this.homeOccupied,
            onTap: () => { this.openDeviceDetail('sensor_bedroom_motion'); }
          })
          SensorMiniItem({
            label: '烟雾',
            valText: this.primarySmokeText,
            isAlert: this.primarySmokeValue >= 120,
            isHighlightOk: false,
            onTap: () => { this.openDeviceDetail('sensor_balcony_smoke'); }
          })
        }
        .width('100%')
        .padding(6)
        .backgroundColor('#FFFFFF')
        .borderRadius(14)
        .border({ width: 1, color: '#E8EEF6' })

        // 5. 下滑控制器区：房间筛选栏 + 8 台家电极简双列图标瓷贴
        Row() {
          Row({ space: 5 }) {
            ForEach(this.store.getRooms(), (room: RoomInfo) => {
              Text(room.shortTag)
                .fontSize(11.5)
                .fontWeight(this.selectedRoom === room.id ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.selectedRoom === room.id ? '#FFFFFF' : '#5B6577')
                .backgroundColor(this.selectedRoom === room.id ? '#0F172A' : '#FFFFFF')
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(14)
                .border({ width: 1, color: this.selectedRoom === room.id ? '#0F172A' : '#E2E8F0' })
                .onClick(() => {
                  this.selectedRoom = room.id;
                  this.rebuildActuatorList();
                })
            }, (room: RoomInfo) => `${room.id}_${this.selectedRoom === room.id}`)
          }

          Blank()

          Text(`开启 ${this.activeActuatorCount}/${this.totalActuatorCount}`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor('#64748B')
        }
        .width('100%')
        .margin({ top: 4 })

        GridRow({ columns: 2, gutter: { x: 8, y: 8 } }) {
          ForEach(this.filteredActuators, (dev: ActuatorDevice) => {
            GridCol() {
              DeviceCard({
                deviceId: dev.id,
                deviceName: dev.name,
                deviceKind: dev.kind,
                online: dev.online,
                powerOn: dev.powerOn,
                alertActive: dev.isAlertActive(),
                primaryValue: dev.getPrimaryValueText(),
                effectiveWatts: dev.getEffectiveWatts(),
                onCardClick: (id: string) => {
                  this.openDeviceDetail(id);
                },
                onTogglePower: (id: string) => {
                  const ok = this.store.toggleActuatorPower(id);
                  if (!ok) {
                    this.showTip('设备离线或不可控，操作已拦截');
                  }
                }
              })
            }
          }, (dev: ActuatorDevice) => `${dev.id}_${this.revision}`)
        }
        .width('100%')
        .padding({ bottom: 18 })
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 4, bottom: 14 })
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    .backgroundColor('#F2F5FA')
  }
}
