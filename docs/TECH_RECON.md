# 《Queen's Domain》Phase 0 技术勘察与挂点记录

> 目标目录：`C:\Program Files (x86)\Steam\steamapps\common\QueensDomain`  
> 主程序：`QueensDomain\Binaries\Win64\QueensDomain-Win64-Shipping.exe`  
> 主资源包：`QueensDomain\Content\Paks\QueensDomain-WindowsNoEditor.pak`

---

## 1. 本地开发工具链清单

- **编译器与构建工具**：Visual Studio Community 2026（MSVC `14.50.35717` + CMake）
- **其他可用语言/工具**：Rust（`cargo`）、Node.js（`node`）、Python（`python`）、Git（`git`）、.NET（`dotnet`）
- **UE 4.27 编辑器**：本机暂未安装（可后续安装 UE 4.27.2 用于打包自定义 `LogicMods` `.pak`，或先通过 UE4SS 运行时动态挂载/原生 HUD 绘制完成原型验证）

---

## 2. 静态解包确认的核心蓝图与挂点（Pak v11）

游戏基于 **Unreal Engine 4.27**（`++UE4+Release-4.27-CL-0`），传统未加密 Pak v11，无 Zen Loader。已从主包 FName/导出信息中定位以下关键蓝图与字段：

### 2.1 玩家角色与状态检测
- **`/Game/Player/FS_PlayerChar.FS_PlayerChar_C`**
  - 关键属性/方法：`Area`、`Current Interact Actor`、`CanInteract`、`CanInteractFlags`、`Dashing`、`CustomDashIsActive`、`CurrentFSMoveIsGrounded`、`PlayerInteractionComponent`、`CurrentGameMenu`、`CacheInputStatePreUIMode`、`CacheSafeLocationState`
  - 用途：读取坐标/朝向、当前区域、是否处于冲刺/空中状态、确保只在安全地面可刻写。
- **`/Game/Player/FS_PlayerController_BP.FS_PlayerController_BP_C`**
  - 关键属性：`bShowMouseCursor`、`bWindowFocused`、`DialogueManager`
  - 用途：控制 UI 模式鼠标显示与视角输入锁定。

### 2.2 交互系统（双保险核心挂点）
- **`/Game/Player/PlayerInteractionComponent.PlayerInteractionComponent_C`**
  - 关键成员：`Current Interact Actor`、`InteractionDistance`、`InteractTrace`、`InteractTargetChanged`、`DisableInteraction`、`FoundInteraction`、`GetInteractInfo`
  - 用途：运行时每帧判断 `Current Interact Actor` 是否有效，保证游戏原生交互永远 100% 优先于谏言阅读。
- **`/Game/LD45/Blueprints/InteractibleInterface.InteractibleInterface_C`**
  - 接口方法：`Interact(InteractingPlayer)`、`GetInteractInfo(IsInteractible, EnableInteractDistanceOverride, InteractDistanceOverride)`
  - 用途：放置前 2.0m 球体扫描，凡实现该接口的 Actor 周边一律禁止刻写。

### 2.3 HUD 与菜单注入
- **`/Game/Player/Assets/Input/FS_HUD.FS_HUD_C`**
  - 关键成员：`CanInteract`、`CanInteractHighlight`、`Current Interact Actor`、`ShouldHideHUD`、`ReceiveDrawHUD`、`InteractBox`
- **`/Game/UI/Menus/PauseMenu.PauseMenu_C`** 与 **`/Game/UI/Menus/GameMenu.GameMenu_C`**
  - 基于 CommonUI 构建：`CommonButtonBase`、`CommonTextBlock`、`FS_Button_C`、`MenuButtonHintsWidget_C`、`MenuBorder`、`AllMenus`、`IsOpen`、`Open`、`Close`、`BlockUnPause`、`ContinueButton`、`OpenJournal`
  - 用途：向 `PauseMenu` 的按钮容器注入「谏言 / Messages」入口按钮，或在其打开期间同步管理谏言菜单开关。
- **`/Game/UI/DialogueSystem/DialogueManager.DialogueManager_C`**
  - 关键方法：`Set Input Mode to UIOnly with Mouselock Setting`、`ForceUIInputModeStatus`、`ShowDialogueWidget`、`HideDialogueWidget`
  - 用途：参考或复用游戏自身的 UI 输入模式切换逻辑。

### 2.4 地面/墙面提示视觉参考
- **`/Game/Blueprints/WallHint/WallHint_Base_BP.WallHint_Base_BP_C`**
  - 基类：`StaticMeshActor`
  - 使用 `/Engine/BasicShapes/Cube` + `WallHint_MA` 材质 + `SetDefaultCustomPrimitiveDataFloat`
  - 用途：参考游戏原生壁画铭文的光效与像素质感设计 `BP_MessageSign`。

---

## 3. 《Queen's Domain》UE4SS 稳定性规范

根据社区实测经验，在本作中使用 UE4SS 需严格遵守以下规则：
1. **版本锁定**：使用 **UE4SS v3.0.1**（`zDEV-UE4SS_v3.0.1.zip`），避免使用 v4.0.0 或实验版（易导致启动 Fatal Error）。
2. **`UE4SS-settings.ini` 必改项**：
   - `bUseUObjectArrayCache = false`
   - `GraphicsAPI = dx11`
3. **线程安全**：严禁在 `LoopAsync` 中调用任何 UObject / UE 引擎 API，所有游戏状态读写必须通过 `ExecuteInGameThread` 或 `LoopInGameThreadWithDelay` 在游戏主线程执行。

---

## 4. Phase 0 实机验证记录（第 1 轮）

2026-12-07 实机运行 UE4SS v3.0.1（Beta #0, `d935b5b`）顺利启动进入游戏主世界，`F6` 与 `F7` 探测正常完成，确认如下运行态事实：
- **玩家实体**：实际生成类为 `FS_Full_PlayerChar_C`（继承自 `FS_PlayerChar_C`），实例位于 `/Game/RuinsLevel/Maps/Ruins_Level_00.Ruins_Level_00:PersistentLevel.FS_Full_PlayerChar_C_...`
- **控制器**：`FS_PlayerController_BP_C`
- **移动与接地状态**：`CharMoveComp`（`CharacterMovementComponent`）可用，`MovementMode = 1`（Walking），`IsMovingOnGround() = true`，`Player.Dashing = false`
- **交互组件**：`PlayerInteractionComponent_C` 可用，`PIC.InteractionDistance = 195.0`（cm），`PIC.DisableInteraction = false`，可读取 `PIC["Current Interact Actor"]`
- **HUD 与对话管理器**：`FS_HUD_C`、`FS_PlayerHUD_C`、`DialogueManager_C` 均正常驻留
- **世界壁画**：当前场景已加载 `51` 个 `WallHint_Base_BP_C` 实例

### 已知崩溃根因与 Lua 调用红线
- **F8 崩溃原因**：在 UE4SS v3.0.1 中调用 `KismetSystemLibrary:SphereOverlapActors(..., ActorClassFilter=nil, ...)` 时，将 Lua `nil` 传入 `UClass*` 参数会在 `ProcessEvent` 参数封送阶段触发空指针/非法类型访问导致游戏崩溃。
- **工程红线**：在 UE4SS Lua 中调用任何 `UFunction` 时，**严禁向 `UObject*` / `UClass*` 参数传递 `nil`**；地面与前向检测统一使用已由内置 `LineTraceMod` 验证安全的 `KismetSystemLibrary:LineTraceSingle`，或传明确有效的 `UClass` / `CreateInvalidObject()`。

---

## 5. Phase 0 实机验证记录（第 2 轮，全量通过）

第 2 轮实机运行全部功能验证通过且**零崩溃**：
- **地面射线检测与坡度计算验证**：`KismetSystemLibrary:LineTraceSingle` 稳定返回 `FS_StaticMeshActor_C`（包含所属流式子关卡名，如 `/Game/RuinsLevel/Maps/070_UpperShell...`）、精确地面落点 `ImpactPoint` 与法线 `ImpactNormal`（实测坡度 `5.79 deg`）。
- **原生交互目标与接口验证**：`PlayerInteractionComponent["Current Interact Actor"]` 准确捕获到当前聚焦的原版交互体（如 `Checkpoint_C /Game/RuinsLevel/Maps/100_GR.100_GR:PersistentLevel.Checkpoint17`，距离 `208.4cm`），且 `KismetSystemLibrary:DoesImplementInterface(cur, InteractibleInterface_C)` 稳定返回 `true`。
- **`PauseMenu_C` 运行态定位验证**：按 `Esc` 打开暂停菜单时，`PauseMenu_C` 在 `FS_GameInstance_C` 下被实例化并挂载到视口（`inVP=true, vis=4`），`WidgetTree.RootWidget` 为 `CanvasPanel_0`（子节点包含 `BG_2`、`UIAspectRatioBox`、`FadeScreen`）。
- **免编辑器复用的原生视觉资产参数**（静态包解析确认）：
  - `/Game/Blueprints/WallHint/WallHint_MA`（`BLEND_Translucent`、`MSM_Unlit`）：暴露纹理参数 `GodTX`、颜色参数 `ColorA` / `ColorB`、标量参数 `brightness` / `opacity` / `colormaskpow`，以及 `RuneVisionMask` / `ActivationHidden`（注：运行态需验证是否依赖 `CustomPrimitiveData` 控制显隐或需选用更轻量的半透明材质）。
  - `/Game/UI/UI_Style/FontStyles/Silver_Font.Silver_Font`（`EFontCacheType::Runtime` 复合字体，自带 `RobotoRegular` 兜底）。
  - `/Game/UI/UI_Style/UIBG_MI.UIBG_MI`（原生暗石板 UI 底板材质）。
