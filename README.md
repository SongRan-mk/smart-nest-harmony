# 智巢中枢（SmartNest）—— 智能家居规则编排与交互仿真系统

> 《移动应用开发基础》期末大作业（主题三：智能场景规则编排与交互仿真系统）  
> 开发者：`SongRan-mk`（独立完成）  
> 仓库地址：`https://github.com/SongRan-mk/smart-nest-harmony`

---

## 1. 项目简介

**智巢中枢（SmartNest）** 是一款基于 **HarmonyOS 5.0.5 (API 17)** 与 **ArkTS / ArkUI** 开发的智能家居中控与自动化规则仿真应用。系统通过面向对象模型抽象多房间传感器与执行器，内置真实的 `IF-THEN` 多条件规则引擎、物理环境反馈仿真器与 `@kit.ArkData` Preferences 持久化能力，支持重启恢复与异常安全拦截。

### 核心特性
- **3D「推门见厅」精装数字孪生沙盘与拟人住户**：基于日/夜双版 3D 精装户型与 3D 渲染级多姿态拟人住户精灵，叠加 ArkUI `Canvas` 实时光影（三房间独立暖光、空调冷风、电动窗帘开合、阳台烟雾/鸣笛、净化器波纹与门锁指示灯）；支持点击落地窗直接拉合窗帘、点击沙发/书桌/大床触发专属姿态（夜间上床自动熄灯）以及点击任意房间空地板自由寻路（离家状态下点击屋内自动推门入厅、玄关换鞋同步红外在位并触发规则引擎）。
- **极简多房间看板与控制**：覆盖客厅、主卧、书房、阳台 4 大区域共 13 台虚拟设备；首页采用「**5 合 1 紧凑环境传感器条**（室温/湿度/光照/在位/烟雾，点击直达调参页） + **8 枚极简苹果/鸿蒙风家电磁贴**」布局，并支持一键情景模式（回家/睡眠/离家布防/应急复位）与突发工况演练。
- **可视化规则编排器**：支持新建、编辑、启停、二次确认删除与试运行自动化规则；支持 `AND / OR` 多条件组合、全部 6 种比较运算符（`>` `>=` `<` `<=` `==` `!=`）、4 级仲裁优先级、防抖冷却时间及表单合法性校验。
- **真实规则引擎与物理仿真**：支持优先级降序调度与同周期执行器冲突仲裁锁定；支持 3 秒自动周期仿真与手动单步推进（响应 Ability 前后台生命周期自动挂起/恢复），模拟昼夜光照、空调降温与空气净化器排烟反馈；基于 `Canvas` 绘制温度/湿度/光照/烟雾/总功耗趋势折线图并估算日耗电量与电费。
- **数据持久化与容错恢复**：接入 `EntryAbility` 上下文与 `Preferences`，所有设备状态、规则修改、历史采样与联动日志均自动落盘并在冷启动后完整恢复；内置离线设备安全拦截与 JSON 损坏回退机制。
- **动态随机 24h 六幕沉浸剧场**：内置 3 套随机昼夜气象日签（`晴热午后` / `多云凉爽` / `阴天闷热`，支持「随机换一天」即时重抽），串联 6 幕贴合真人作息的连续剧情（`08:00 晨醒` → `10:00 离家` → `14:00 午归` → `19:00 入夜办公` → `21:00 晚间工况/仲裁` → `22:30 深夜熄灯安睡`），全程真实驱动规则引擎与 3D 沙盘联动。
- **Mock 自检与单元测试**：应用内置一键 5 项三类（正常/边界/异常）Mock 自检台，并在 `entry/src/test` 中提供完整的 Hypium 单元测试套件（`hvigorw test` 全部 18 项测试 100% 通过）。

---

## 2. 开发环境与运行方式

### 开发环境
- **IDE**：DevEco Studio（支持 HarmonyOS 5.0.5 / API 17）
- **Target / Compatible SDK**：`5.0.5(17)`
- **开发语言与框架**：ArkTS + ArkUI + Ability Kit + ArkData + Hypium 测试框架

### 本地运行步骤
1. 克隆仓库并打开工程：
   ```bash
   git clone https://github.com/SongRan-mk/smart-nest-harmony.git
   ```
2. 使用 **DevEco Studio** 打开项目根目录 `smart-nest-harmony`。
3. 等待 Ohpm / Hvigor 同步完成，选择 **HarmonyOS Emulator（模拟器）** 或已连接的真机。
4. 点击右上角 **Run (`entry`)** 启动应用。
5. 运行单元测试：右键 `entry/src/test/RuleEngine.test.ets` 选择 **Run 'RuleEngine.test.ets'**（或命令行执行 `hvigorw test`），即可执行全部 18 项 Hypium 单元测试（含 17 项核心引擎/仿真/3D 交互 Mock 用例 + 1 项基础用例）。

---

## 3. 工程目录结构

```text
entry/src/
├── main/ets/
│   ├── entryability/EntryAbility.ets       # Ability Kit 生命周期与持久化初始化/后台落盘
│   ├── model/
│   │   ├── Types.ets                       # 核心枚举与规则/日志/场景接口
│   │   ├── DeviceModels.ets                # BaseDevice -> SensorDevice / ActuatorDevice OOP 模型
│   │   ├── DefaultDataFactory.ets          # 默认 4 房间、13 设备、5 规则、4 场景工厂
│   │   └── NavTypes.ets                    # Navigation 路由参数定义
│   ├── service/
│   │   ├── RuleEngine.ets                  # 规则校验、AND/OR 条件求值、冷却防抖与动作执行
│   │   ├── SimulationEngine.ets            # 物理环境反馈仿真、功耗计算与趋势采样
│   │   ├── PersistenceService.ets          # ArkData Preferences 读写与损坏回退
│   │   └── SmartHomeStore.ets              # 全局响应式状态协调中心、随机24h剧场与内置 Mock 自检
│   ├── components/
│   │   ├── DeviceCard.ets                  # 极简苹果/鸿蒙风家电磁贴组件（SymbolGlyph + 快捷开关）
│   │   ├── EnvironmentChart.ets            # Canvas 环境趋势折线图组件
│   │   └── HomeFloorPlan.ets               # 3D「推门见厅」精装数字孪生沙盘与拟人住户组件
│   ├── view/
│   │   ├── DashboardView.ets               # 极简智居看板（3D沙盘 + 5合1传感器条 + 8枚家电磁贴）
│   │   ├── RulesView.ets                   # 规则编排页
│   │   ├── SimulationView.ets              # 仿真趋势与自检页
│   │   └── LogsView.ets                    # 联动日志与存储管理页
│   └── pages/
│       ├── Index.ets                       # Navigation + Tabs 主框架
│       ├── DeviceDetailPage.ets            # 设备详情、滑块仿真与离线故障切换页
│       └── RuleEditorPage.ets              # 规则新建与编辑页
└── test/
    ├── List.test.ets
    └── RuleEngine.test.ets                 # 正常/边界/异常三类 Hypium 单元测试
```

---

## 4. 运行效果展示

### 4.1 应用主要页面截图

| 3D「推门见厅」昼间沙盘与制冷联动 | 烟雾告警住户挥手扇烟应急动作 | 夜间办公与 8 枚极简家电磁贴 |
| :---: | :---: | :---: |
| ![3D看板](docs/screenshots/dashboard.jpeg) | ![烟雾应急](docs/screenshots/dashboard_smoke.jpeg) | ![极简磁贴](docs/screenshots/dashboard_tiles.jpeg) |

| 规则编排与优先级仲裁 | 仿真趋势与能耗拆解 | 内置三类 Mock 自检 (`5/5 PASS`) | 联动与仲裁日志 |
| :---: | :---: | :---: | :---: |
| ![规则](docs/screenshots/rules.jpeg) | ![仿真](docs/screenshots/simulation.jpeg) | ![自检](docs/screenshots/mock_diag.jpeg) | ![日志](docs/screenshots/logs.jpeg) |

### 4.2 实际运行录屏

https://github.com/user-attachments/assets/56935248-9f43-4aeb-b024-d722c65742a6

> 录屏含同步语音解说与中文字幕，完整展示：动态随机气象 24h 六幕闭环演播（含 `14:00` 高温降温消警、`21:00` 突发 165ppm 烟雾住户挥手扇烟与优先级冲突仲裁及自动自愈解除、`22:30` 熄灯安睡）→ 3D 沙盘直点窗帘交互 → 下滑 5 合 1 传感条与 8 枚可控执行器磁贴 → 5 条自动化规则 → Canvas 趋势图与 `5/5 PASS` Mock 自检 → 联动日志 → 划掉后台彻底关闭重启后本地持久化恢复。
>
> 备用下载：[smart-nest-demo.mp4 (8.7 MB)](https://github.com/SongRan-mk/smart-nest-harmony/raw/main/docs/demo/smart-nest-demo.mp4)

---

## 5. 需求文档
- 详细需求分析、系统架构、数据结构与接口约定见：[软件需求说明书](docs/软件需求说明书.md)
