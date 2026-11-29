import { DeviceKind } from '../model/Types';

/**
 * 极简苹果/鸿蒙风家电磁贴组件（仅用于执行器设备）
 * 左：官方 SymbolGlyph 图标圆角底框 | 中：短设备名 + 一行精简状态 | 右：快捷胶囊开关
 * 开启时白底彩框高亮，待机时柔和弱化，一眼分清当前运行设备
 */
@Component
export struct DeviceCard {
  @Prop deviceId: string = '';
  @Prop deviceName: string = '';
  @Prop deviceKind: DeviceKind = DeviceKind.SMART_LIGHT;
  @Prop online: boolean = true;
  @Prop powerOn: boolean = false;
  @Prop alertActive: boolean = false;
  @Prop primaryValue: string = '';
  @Prop effectiveWatts: number = 0;

  onCardClick: (deviceId: string) => void = () => {};
  onTogglePower: (deviceId: string) => void = () => {};

  private getShortName(): string {
    switch (this.deviceId) {
      case 'act_living_ac': return '变频空调';
      case 'act_living_light': return '客厅主灯';
      case 'act_living_curtain': return '电动窗帘';
      case 'act_bedroom_light': return '主卧床头灯';
      case 'act_bedroom_purifier': return '空气净化器';
      case 'act_study_lamp': return '书房护眼灯';
      case 'act_entry_lock': return '入户智能锁';
      case 'act_balcony_siren': return '声光报警器';
      default: return this.deviceName;
    }
  }

  private getCompactStatus(): string {
    if (!this.online) {
      return '已离线';
    }
    if (this.deviceKind === DeviceKind.SMART_LOCK) {
      return this.powerOn ? '已安全反锁' : '未上锁';
    }
    if (this.deviceKind === DeviceKind.ALARM_SIREN) {
      return this.powerOn ? '鸣笛告警中' : '安防待机';
    }
    if (!this.powerOn) {
      return this.deviceKind === DeviceKind.AIR_CONDITIONER || this.deviceKind === DeviceKind.AIR_PURIFIER
        ? '待机'
        : '已关闭';
    }
    if (this.deviceKind === DeviceKind.SMART_CURTAIN) {
      return `开度 ${this.primaryValue}`;
    }
    if (this.deviceKind === DeviceKind.AIR_CONDITIONER) {
      return `制冷 ${this.primaryValue} · ${this.effectiveWatts}W`;
    }
    if (this.deviceKind === DeviceKind.AIR_PURIFIER) {
      return `档位 ${this.primaryValue} · ${this.effectiveWatts}W`;
    }
    return `亮度 ${this.primaryValue} · ${this.effectiveWatts}W`;
  }

  private getSymbolResource(): Resource {
    if (this.deviceId === 'act_bedroom_light') {
      return $r('sys.symbol.moon_fill');
    }
    if (this.deviceId === 'act_study_lamp') {
      return $r('sys.symbol.lightbulb_max_fill');
    }
    switch (this.deviceKind) {
      case DeviceKind.AIR_CONDITIONER:
        return $r('sys.symbol.snowflake');
      case DeviceKind.SMART_LIGHT:
        return $r('sys.symbol.lamp_ceiling_light');
      case DeviceKind.SMART_CURTAIN:
        return $r('sys.symbol.rectangle_split_3x1');
      case DeviceKind.AIR_PURIFIER:
        return $r('sys.symbol.wind');
      case DeviceKind.SMART_LOCK:
        return this.powerOn ? $r('sys.symbol.lock_fill') : $r('sys.symbol.lock_open_fill');
      case DeviceKind.ALARM_SIREN:
        return $r('sys.symbol.bell_fill');
      default:
        return $r('sys.symbol.lightbulb');
    }
  }

  private isHighlighted(): boolean {
    if (!this.online) {
      return false;
    }
    if (this.alertActive) {
      return true;
    }
    return this.powerOn;
  }

  private getAccentColor(): string {
    if (this.alertActive || this.deviceKind === DeviceKind.ALARM_SIREN) {
      return '#FF4D4F';
    }
    if (this.deviceKind === DeviceKind.SMART_LIGHT) {
      return '#D97706';
    }
    if (this.deviceKind === DeviceKind.AIR_PURIFIER || this.deviceKind === DeviceKind.SMART_LOCK) {
      return '#059669';
    }
    return '#1677FF';
  }

  private getIconBgColor(): string {
    if (!this.isHighlighted()) {
      return '#EDF1F7';
    }
    if (this.alertActive || this.deviceKind === DeviceKind.ALARM_SIREN) {
      return '#FF4D4F';
    }
    if (this.deviceKind === DeviceKind.SMART_LIGHT) {
      return '#FEF3C7';
    }
    if (this.deviceKind === DeviceKind.AIR_PURIFIER || this.deviceKind === DeviceKind.SMART_LOCK) {
      return '#D1FAE5';
    }
    return '#E6F4FF';
  }

  private getIconFgColor(): string {
    if (!this.isHighlighted()) {
      return '#8C95A6';
    }
    if (this.alertActive || this.deviceKind === DeviceKind.ALARM_SIREN) {
      return '#FFFFFF';
    }
    return this.getAccentColor();
  }

  private getCardBorderColor(): string {
    if (!this.isHighlighted()) {
      return '#E8EDF5';
    }
    if (this.alertActive || this.deviceKind === DeviceKind.ALARM_SIREN) {
      return '#FFA39E';
    }
    if (this.deviceKind === DeviceKind.SMART_LIGHT) {
      return '#FDE68A';
    }
    if (this.deviceKind === DeviceKind.AIR_PURIFIER || this.deviceKind === DeviceKind.SMART_LOCK) {
      return '#A7F3D0';
    }
    return '#BAE0FF';
  }

  build() {
    Row({ space: 8 }) {
      // 左侧矢量图标底框
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(this.getSymbolResource())
          .fontSize(18)
          .fontColor([this.getIconFgColor()])
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor(this.getIconBgColor())

      // 中部两行极简信息
      Column({ space: 2 }) {
        Text(this.getShortName())
          .fontSize(12.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.isHighlighted() ? '#0F172A' : '#475569')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Text(this.getCompactStatus())
          .fontSize(10.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isHighlighted() ? this.getAccentColor() : '#94A3B8')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // 右侧快捷开关
      Toggle({ type: ToggleType.Switch, isOn: this.powerOn })
        .selectedColor(this.getAccentColor())
        .switchPointColor('#FFFFFF')
        .enabled(this.online)
        .width(36)
        .height(20)
        .onChange((isOn: boolean) => {
          if (isOn !== this.powerOn) {
            this.onTogglePower(this.deviceId);
          }
        })
    }
    .width('100%')
    .height(58)
    .padding({ left: 10, right: 8, top: 8, bottom: 8 })
    .backgroundColor(this.alertActive ? '#FFF2F0' : (this.isHighlighted() ? '#FFFFFF' : '#B8FFFFFF'))
    .opacity(this.online ? 1 : 0.58)
    .borderRadius(15)
    .border({ width: 1, color: this.getCardBorderColor() })
    .shadow({
      radius: this.isHighlighted() ? 8 : 3,
      color: this.isHighlighted() ? '#121677FF' : '#06000000',
      offsetX: 0,
      offsetY: 2
    })
    .onClick(() => {
      this.onCardClick(this.deviceId);
    })
  }
}
