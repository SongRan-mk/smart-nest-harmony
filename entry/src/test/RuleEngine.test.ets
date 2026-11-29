import { describe, it, expect } from '@ohos/hypium';
import { ActuatorDevice, SensorDevice } from '../main/ets/model/DeviceModels';
import {
  AutomationRule,
  ConditionOperator,
  DeviceKind,
  LogicOperator,
  MetricKey,
  RoomId,
  RulePriority
} from '../main/ets/model/Types';
import { PersistenceService } from '../main/ets/service/PersistenceService';
import { RuleEngine } from '../main/ets/service/RuleEngine';
import { SimulationEngine } from '../main/ets/service/SimulationEngine';
import { SmartHomeStore } from '../main/ets/service/SmartHomeStore';

export default function ruleEngineTest() {
  describe('SmartNestRuleEngineAndSimTests', () => {
    // 1. 正常用例：高温触发空调制冷联动
    it('normal_high_temp_triggers_ac', 0, () => {
      const temp = new SensorDevice(
        's_temp', 'Mock温度计', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
        MetricKey.TEMPERATURE, 29.5, '℃', 0, 55, 30
      );
      const ac = new ActuatorDevice(
        'a_ac', 'Mock空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
        false, 26, 16, 30, '℃', '制冷', 1200
      );
      const rule: AutomationRule = {
        id: 'r_1',
        name: '高温制冷',
        description: '',
        enabled: true,
        logic: LogicOperator.AND,
        conditions: [
          { id: 'c1', deviceId: 's_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }
        ],
        actions: [
          { id: 'act1', deviceId: 'a_ac', targetPowerOn: true, targetLevel: 24, targetMode: '强力制冷' }
        ],
        cooldownMs: 5000,
        lastTriggeredAt: 0,
        triggerCount: 0
      };

      const res = RuleEngine.evaluateRule(rule, [temp, ac], 10000);
      expect(res.triggered).assertTrue();
      expect(ac.powerOn).assertTrue();
      expect(ac.levelValue).assertEqual(24);
      expect(rule.triggerCount).assertEqual(1);
    });

    // 2. 正常用例：AND 与 OR 多条件组合逻辑
    it('normal_and_or_logic_combination', 0, () => {
      const light = new SensorDevice(
        's_light', 'Mock光照', RoomId.LIVING_ROOM, DeviceKind.LIGHT_SENSOR,
        MetricKey.ILLUMINANCE, 90, 'lux', 0, 1200, 1000
      );
      const motion = new SensorDevice(
        's_motion', 'Mock红外', RoomId.BEDROOM, DeviceKind.MOTION_SENSOR,
        MetricKey.MOTION_DETECTED, 0, '', 0, 1, 2
      );
      const lamp = new ActuatorDevice(
        'a_lamp', 'Mock主灯', RoomId.LIVING_ROOM, DeviceKind.SMART_LIGHT,
        false, 80, 10, 100, '%', '暖白', 40
      );

      const andRule: AutomationRule = {
        id: 'r_and', name: '暗光且有人', description: '', enabled: true, logic: LogicOperator.AND,
        conditions: [
          { id: 'c1', deviceId: 's_light', metricKey: MetricKey.ILLUMINANCE, operator: ConditionOperator.LT, threshold: 150 },
          { id: 'c2', deviceId: 's_motion', metricKey: MetricKey.MOTION_DETECTED, operator: ConditionOperator.EQ, threshold: 1 }
        ],
        actions: [{ id: 'a1', deviceId: 'a_lamp', targetPowerOn: true, targetLevel: 75 }],
        cooldownMs: 0, lastTriggeredAt: 0, triggerCount: 0
      };

      const andRes = RuleEngine.evaluateRule(andRule, [light, motion, lamp], 1000);
      expect(andRes.triggered).assertFalse();
      expect(lamp.powerOn).assertFalse();

      andRule.logic = LogicOperator.OR;
      const orRes = RuleEngine.evaluateRule(andRule, [light, motion, lamp], 2000);
      expect(orRes.triggered).assertTrue();
      expect(lamp.powerOn).assertTrue();
    });

    // 3. 正常用例：仿真引擎物理反馈与总功耗计算
    it('normal_simulation_physics_cooling_and_watts', 0, () => {
      const temp = new SensorDevice(
        'sensor_living_temp', '客厅温度计', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
        MetricKey.TEMPERATURE, 30.0, '℃', 0, 55, 30, 1
      );
      const ac = new ActuatorDevice(
        'act_living_ac', '客厅空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
        true, 24, 16, 30, '℃', '制冷', 1200
      );

      const stepRes = SimulationEngine.stepEnvironment([temp, ac], 3);
      expect(temp.value < 30.0).assertTrue();
      expect(stepRes.snapshot.totalWatts).assertEqual(1201);
    });

    // 4. 边界用例：临界阈值严格相等判定 (> vs >=)
    it('boundary_strict_threshold_equal_not_trigger', 0, () => {
      const temp = new SensorDevice(
        's_temp', 'Mock温度计', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
        MetricKey.TEMPERATURE, 28.0, '℃', 0, 55, 30
      );
      const ac = new ActuatorDevice(
        'a_ac', 'Mock空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
        false, 26, 16, 30, '℃', '制冷', 1200
      );
      const ruleGt: AutomationRule = {
        id: 'r_gt', name: '严格大于28', description: '', enabled: true, logic: LogicOperator.AND,
        conditions: [{ id: 'c1', deviceId: 's_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }],
        actions: [{ id: 'a1', deviceId: 'a_ac', targetPowerOn: true }],
        cooldownMs: 0, lastTriggeredAt: 0, triggerCount: 0
      };

      const resGt = RuleEngine.evaluateRule(ruleGt, [temp, ac], 5000);
      expect(resGt.triggered).assertFalse();
      expect(ac.powerOn).assertFalse();

      ruleGt.conditions[0].operator = ConditionOperator.GTE;
      const resGte = RuleEngine.evaluateRule(ruleGt, [temp, ac], 6000);
      expect(resGte.triggered).assertTrue();
      expect(ac.powerOn).assertTrue();
    });

    // 5. 边界用例：冷却防抖时间边界 (4999ms 拦截，5000ms 放行)
    it('boundary_cooldown_debounce', 0, () => {
      const temp = new SensorDevice(
        's_temp', 'Mock温度计', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
        MetricKey.TEMPERATURE, 30.0, '℃', 0, 55, 30
      );
      const ac = new ActuatorDevice(
        'a_ac', 'Mock空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
        false, 26, 16, 30, '℃', '制冷', 1200
      );
      const rule: AutomationRule = {
        id: 'r_cd', name: '冷却测试', description: '', enabled: true, logic: LogicOperator.AND,
        conditions: [{ id: 'c1', deviceId: 's_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }],
        actions: [{ id: 'a1', deviceId: 'a_ac', targetPowerOn: true }],
        cooldownMs: 5000, lastTriggeredAt: 0, triggerCount: 0
      };

      const first = RuleEngine.evaluateRule(rule, [temp, ac], 10000);
      expect(first.triggered).assertTrue();

      const insideCooldown = RuleEngine.evaluateRule(rule, [temp, ac], 14999);
      expect(insideCooldown.triggered).assertFalse();
      expect(rule.triggerCount).assertEqual(1);

      const afterCooldown = RuleEngine.evaluateRule(rule, [temp, ac], 15000);
      expect(afterCooldown.triggered).assertTrue();
      expect(rule.triggerCount).assertEqual(2);
    });

    // 6. 边界用例：传感器极值量程钳制
    it('boundary_sensor_value_clamping', 0, () => {
      const smoke = new SensorDevice(
        's_smoke', '烟雾', RoomId.BALCONY, DeviceKind.SMOKE_SENSOR,
        MetricKey.SMOKE_LEVEL, 20, 'ppm', 0, 500, 120
      );
      smoke.updateReading(999);
      expect(smoke.value).assertEqual(500);
      smoke.updateReading(-50);
      expect(smoke.value).assertEqual(0);
    });

    // 7. 异常用例：执行器离线时安全拦截联动动作
    it('abnormal_offline_actuator_intercepted', 0, () => {
      const temp = new SensorDevice(
        's_temp', 'Mock温度计', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
        MetricKey.TEMPERATURE, 33.0, '℃', 0, 55, 30
      );
      const ac = new ActuatorDevice(
        'a_ac', '离线空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
        false, 26, 16, 30, '℃', '制冷', 1200
      );
      ac.setOnline(false);

      const rule: AutomationRule = {
        id: 'r_off', name: '离线安全测试', description: '', enabled: true, logic: LogicOperator.AND,
        conditions: [{ id: 'c1', deviceId: 's_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }],
        actions: [{ id: 'a1', deviceId: 'a_ac', targetPowerOn: true, targetLevel: 23 }],
        cooldownMs: 0, lastTriggeredAt: 0, triggerCount: 0
      };

      const summary = RuleEngine.runCycle([rule], [temp, ac], 20000);
      expect(summary.triggeredCount).assertEqual(0);
      expect(summary.errorCount).assertEqual(1);
      expect(ac.powerOn).assertFalse();
    });

    // 8. 异常用例：非法规则校验与 NaN 数值拦截
    it('abnormal_invalid_rule_and_nan_input', 0, () => {
      const sensor = new SensorDevice(
        's_temp', '温度', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
        MetricKey.TEMPERATURE, 25.0, '℃', 0, 55, 30
      );
      const ok = sensor.updateReading(Number.NaN);
      expect(ok).assertFalse();
      expect(sensor.value).assertEqual(25.0);

      const invalidRule: AutomationRule = {
        id: 'r_bad', name: '   ', description: '', enabled: true, logic: LogicOperator.AND,
        conditions: [], actions: [], cooldownMs: -1, lastTriggeredAt: 0, triggerCount: 0
      };
      const check = RuleEngine.validateRule(invalidRule);
      expect(check.valid).assertFalse();
    });

    // 9. 异常用例：损坏持久化 JSON 安全回退不崩溃
    it('abnormal_corrupted_persistence_json_recovery', 0, () => {
      const recovered = PersistenceService.parseRawSnapshot(
        '{corrupted_json',
        '[]',
        '',
        '',
        ''
      );
      expect(recovered === undefined).assertTrue();
    });

    // 10. 边界/算法用例：高优先级应急规则与常规规则并发冲突仲裁
    it('boundary_priority_conflict_arbitration', 0, () => {
      const temp = new SensorDevice(
        's_temp', '客厅温度', RoomId.LIVING_ROOM, DeviceKind.TEMPERATURE_SENSOR,
        MetricKey.TEMPERATURE, 31.5, '℃', 0, 55, 30
      );
      const smoke = new SensorDevice(
        's_smoke', '阳台烟雾', RoomId.BALCONY, DeviceKind.SMOKE_SENSOR,
        MetricKey.SMOKE_LEVEL, 185, 'ppm', 0, 500, 120
      );
      const curtain = new ActuatorDevice(
        'a_curtain', '电动窗帘', RoomId.LIVING_ROOM, DeviceKind.SMART_CURTAIN,
        true, 60, 0, 100, '%', '开度', 35
      );
      const ac = new ActuatorDevice(
        'a_ac', '客厅空调', RoomId.LIVING_ROOM, DeviceKind.AIR_CONDITIONER,
        false, 26, 16, 30, '℃', '制冷', 1200
      );

      // 常规优先级排在数组前面，验证引擎真实按 priority 降序排序而非数组顺序
      const normalHeatRule: AutomationRule = {
        id: 'r_heat', name: '高温遮阳', description: '', enabled: true, priority: RulePriority.NORMAL,
        logic: LogicOperator.AND,
        conditions: [{ id: 'c_h', deviceId: 's_temp', metricKey: MetricKey.TEMPERATURE, operator: ConditionOperator.GT, threshold: 28 }],
        actions: [
          { id: 'a_ac', deviceId: 'a_ac', targetPowerOn: true, targetLevel: 24 },
          { id: 'a_curt_30', deviceId: 'a_curtain', targetPowerOn: true, targetLevel: 30, targetMode: '遮阳' }
        ],
        cooldownMs: 0, lastTriggeredAt: 0, triggerCount: 0
      };
      const emergencySmokeRule: AutomationRule = {
        id: 'r_smoke', name: '烟雾应急通风', description: '', enabled: true, priority: RulePriority.EMERGENCY,
        logic: LogicOperator.OR,
        conditions: [{ id: 'c_s', deviceId: 's_smoke', metricKey: MetricKey.SMOKE_LEVEL, operator: ConditionOperator.GTE, threshold: 120 }],
        actions: [
          { id: 'a_curt_100', deviceId: 'a_curtain', targetPowerOn: true, targetLevel: 100, targetMode: '紧急通风' }
        ],
        cooldownMs: 0, lastTriggeredAt: 0, triggerCount: 0
      };

      const summary = RuleEngine.runCycle([normalHeatRule, emergencySmokeRule], [temp, smoke, curtain, ac], 30000);
      expect(summary.triggeredCount).assertEqual(2);
      expect(summary.conflictSkippedCount).assertEqual(1);
      expect(curtain.levelValue).assertEqual(100);
      expect(ac.powerOn).assertTrue();
      expect(ac.levelValue).assertEqual(24);
    });

    // 11. 正常用例：!= (NEQ) 运算符求值验证
    it('normal_neq_operator_evaluation', 0, () => {
      const motion = new SensorDevice(
        's_motion', '人体红外', RoomId.BEDROOM, DeviceKind.MOTION_SENSOR,
        MetricKey.MOTION_DETECTED, 0, '', 0, 1, 2
      );
      const lamp = new ActuatorDevice(
        'a_lamp', '卧室灯', RoomId.BEDROOM, DeviceKind.SMART_LIGHT,
        true, 50, 10, 100, '%', '夜灯', 24
      );
      const neqRule: AutomationRule = {
        id: 'r_neq', name: '无人自动关灯', description: '', enabled: true, priority: RulePriority.LOW,
        logic: LogicOperator.AND,
        conditions: [{ id: 'c_neq', deviceId: 's_motion', metricKey: MetricKey.MOTION_DETECTED, operator: ConditionOperator.NEQ, threshold: 1 }],
        actions: [{ id: 'a_off', deviceId: 'a_lamp', targetPowerOn: false }],
        cooldownMs: 0, lastTriggeredAt: 0, triggerCount: 0
      };
      const res = RuleEngine.evaluateRule(neqRule, [motion, lamp], 40000);
      expect(res.triggered).assertTrue();
      expect(lamp.powerOn).assertFalse();
    });

    // 12. 正常用例：场景切换同步人体红外在位状态（离家=无人，睡眠/回家=有人）
    it('normal_scene_away_and_sleep_motion_sync', 0, () => {
      const store = SmartHomeStore.getInstance();
      const motion = store.getDeviceById('sensor_bedroom_motion');
      expect(motion instanceof SensorDevice).assertTrue();
      const sensor = motion as SensorDevice;
      sensor.setOnline(true);

      store.applyScene('scene_away');
      expect(sensor.value).assertEqual(0);
      expect(sensor.getPrimaryValueText()).assertEqual('无人');
      expect(store.isHomeOccupied()).assertFalse();

      // 离家无人状态下夜幕降临不应强制改为有人
      store.triggerDrill('nightfall');
      expect(sensor.value).assertEqual(0);

      // 切换睡眠模式后同步为有人
      store.applyScene('scene_sleep');
      expect(sensor.value).assertEqual(1);
      expect(sensor.getPrimaryValueText()).assertEqual('有人');
      expect(store.isHomeOccupied()).assertTrue();
    });

    // 13. 正常用例：24h 智巢一天沉浸剧场 6 幕连续推进（含19点书房办公与22:30熄灯安睡）
    it('normal_day_theater_six_stages_execution', 0, () => {
      const store = SmartHomeStore.getInstance();
      store.stopDayTheater();
      store.setWeatherProfileForTest(0);
      store.jumpToTheaterStage(6);

      // 第 1 幕：08:00 清晨唤醒
      const s1 = store.stepDayTheaterNext();
      expect(s1.stageIndex).assertEqual(1);
      expect(store.getCurrentVirtualTimeText()).assertEqual('08:00');
      expect(store.isHomeOccupied()).assertTrue();

      // 第 2 幕：10:00 离家布防 -> 无人、保持白昼明亮(lux >= 200)且未误开灯
      const s2 = store.stepDayTheaterNext();
      expect(s2.stageIndex).assertEqual(2);
      expect(store.isHomeOccupied()).assertFalse();
      const lightSensor = store.getDeviceById('sensor_living_light') as SensorDevice;
      expect(lightSensor.value >= 200).assertTrue();
      const livingLight = store.getDeviceById('act_living_light') as ActuatorDevice;
      expect(livingLight.powerOn).assertFalse();

      // 第 3 幕：14:00 午归热浪 -> 晴热日随机高温 > 28℃ 且有人触发空调 24℃ 与窗帘 30%
      const s3 = store.stepDayTheaterNext();
      expect(s3.stageIndex).assertEqual(3);
      const ac = store.getDeviceById('act_living_ac') as ActuatorDevice;
      const curtain = store.getDeviceById('act_living_curtain') as ActuatorDevice;
      expect(ac.powerOn).assertTrue();
      expect(ac.levelValue).assertEqual(24);
      expect(curtain.levelValue).assertEqual(30);

      // 第 4 幕：19:00 入夜办公（14点午归后仍在室内，傍晚移步书房）-> 暗光亮灯且书房灯开启（绝非19点上床）
      const s4 = store.stepDayTheaterNext();
      expect(s4.stageIndex).assertEqual(4);
      expect(s4.stageTag).assertEqual('19:00 办公');
      expect(store.isHomeOccupied()).assertTrue();
      const studyLamp = store.getDeviceById('act_study_lamp') as ActuatorDevice;
      const bedLight = store.getDeviceById('act_bedroom_light') as ActuatorDevice;
      expect(livingLight.powerOn).assertTrue();
      expect(studyLamp.powerOn).assertTrue();
      expect(bedLight.powerOn).assertFalse();

      // 第 5 幕：21:00 并发烟雾与高温 -> 紧急规则优先锁定窗帘 100% 通风并拉响警报
      const s5 = store.stepDayTheaterNext();
      expect(s5.stageIndex).assertEqual(5);
      const siren = store.getDeviceById('act_balcony_siren') as ActuatorDevice;
      expect(s5.totalStages).assertEqual(6);
      expect(siren.powerOn).assertTrue();
      expect(curtain.levelValue).assertEqual(100);

      // 第 6 幕：22:30 深夜熄灯安睡 -> 全屋灯光均关闭
      const s6 = store.stepDayTheaterNext();
      expect(s6.stageIndex).assertEqual(6);
      expect(store.getCurrentVirtualTimeText()).assertEqual('22:30');
      expect(livingLight.powerOn).assertFalse();
      expect(studyLamp.powerOn).assertFalse();
      expect(bedLight.powerOn).assertFalse();
      expect(siren.powerOn).assertFalse();
    });

    // 14. 闭环自愈用例：24h 仿真遇到 21:00 告警时暂缓推进，自动物理降温排烟后进入 22:30 熄灯安睡并圆满完成
    it('normal_day_theater_holds_until_alerts_cleared', 0, () => {
      const store = SmartHomeStore.getInstance();
      store.setWeatherProfileForTest(0);
      store.jumpToTheaterStage(5);

      const temp = store.getDeviceById('sensor_living_temp') as SensorDevice;
      const smoke = store.getDeviceById('sensor_balcony_smoke') as SensorDevice;
      const siren = store.getDeviceById('act_balcony_siren') as ActuatorDevice;
      const startTemp = temp.value;
      const startSmoke = smoke.value;

      // 初始进入 21:00：存在高温+烟雾+鸣笛告警
      expect(store.hasPendingTheaterAnomaly()).assertTrue();
      expect(siren.powerOn).assertTrue();

      // 第 1 次自动步进：必须停留在第 5 幕(21:00)消警，且温度和烟雾真实下降
      const t1 = store.tickDayTheaterAuto();
      expect(t1.stageIndex).assertEqual(5);
      expect(t1.completed).assertFalse();
      expect(temp.value < startTemp).assertTrue();
      expect(smoke.value < startSmoke).assertTrue();

      // 继续步进直到异常全部消除并自动完成 24h 仿真（第 6 幕 22:30 熄灯入眠）
      let guard = 0;
      let status = t1;
      while (!status.completed && guard < 12) {
        status = store.tickDayTheaterAuto();
        guard += 1;
      }

      expect(status.completed).assertTrue();
      expect(status.stageIndex).assertEqual(6);
      expect(store.getActiveAlertCount()).assertEqual(0);
      expect(temp.value < 28.0).assertTrue();
      expect(smoke.value <= 35).assertTrue();
      expect(siren.powerOn).assertFalse();
    });

    // 15. 正常节能逻辑用例：离家无人时遇高温不误开空调，切换有人后立即开启制冷
    it('normal_away_heatwave_no_ac_waste', 0, () => {
      const store = SmartHomeStore.getInstance();
      const heatRule = store.getRuleById('rule_high_temp_ac');
      if (heatRule) {
        heatRule.lastTriggeredAt = 0;
      }
      store.applyScene('scene_away');
      const ac = store.getDeviceById('act_living_ac') as ActuatorDevice;
      expect(store.isHomeOccupied()).assertFalse();
      expect(ac.powerOn).assertFalse();

      // 无人状态下注入 31.5℃ 高温 -> 不应浪费电开启空调
      store.triggerDrill('heatwave');
      expect(ac.powerOn).assertFalse();

      // 有人归家后再次评估 -> 立即开启空调制冷至 24℃
      store.updateSensorValue('sensor_bedroom_motion', 1);
      expect(store.isHomeOccupied()).assertTrue();
      expect(ac.powerOn).assertTrue();
      expect(ac.levelValue).assertEqual(24);
    });

    // 16. 动态随机气象用例：切换多云凉爽气象后午归室温 <= 28℃，引擎真实判定不开空调
    it('normal_random_cool_weather_keeps_ac_standby', 0, () => {
      const store = SmartHomeStore.getInstance();
      store.setWeatherProfileForTest(1); // 多云凉爽 · 平稳安宁
      const st = store.jumpToTheaterStage(3);
      const temp = store.getDeviceById('sensor_living_temp') as SensorDevice;
      const ac = store.getDeviceById('act_living_ac') as ActuatorDevice;
      expect(st.weatherName.indexOf('凉爽') >= 0).assertTrue();
      expect(temp.value <= 28.0).assertTrue();
      expect(ac.powerOn).assertFalse();

      const nextSt = store.rerollTheaterWeather(true);
      expect(nextSt.weatherName !== st.weatherName).assertTrue();
    });

    // 17. 3D 沙盘交互用例：离家暗光下点屋里推门归家触发亮灯 + 落地窗直控电动窗帘
    it('normal_3d_enter_home_and_curtain_direct_toggle', 0, () => {
      const store = SmartHomeStore.getInstance();
      store.applyScene('scene_away');
      store.updateSensorValue('sensor_living_light', 60);
      const livingLight = store.getDeviceById('act_living_light') as ActuatorDevice;
      const curtain = store.getDeviceById('act_living_curtain') as ActuatorDevice;
      expect(store.isHomeOccupied()).assertFalse();
      expect(livingLight.powerOn).assertFalse();

      // 离家状态点击屋内 -> 推门归家置为有人并触发暗光有人照明规则
      store.notifyResidentEnteredHome('客厅');
      expect(store.isHomeOccupied()).assertTrue();
      expect(livingLight.powerOn).assertTrue();

      // 直接点击落地窗切换窗帘开合
      curtain.setOnline(true);
      curtain.setPower(true);
      curtain.setLevel(85);
      store.toggleCurtainDirect();
      expect(curtain.powerOn).assertFalse();
      expect(curtain.levelValue).assertEqual(0);
      store.toggleCurtainDirect();
      expect(curtain.powerOn).assertTrue();
      expect(curtain.levelValue).assertEqual(85);
    });
  });
}
