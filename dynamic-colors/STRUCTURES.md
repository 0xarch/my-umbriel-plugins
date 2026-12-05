# Dynamic Colors

## 工作流程

`service.luau` 管理壁纸、方案 JSON 与算法文件检查、hook IPC、任务合并、过期结果丢弃、重试和主题应用。`generate.py` 负责取主色、调用方案算法、应用颜色覆盖并校验结果，service 将当前任务的结果原子重命名为 Noctalia 配置目录下的 `palettes/generated.json`。

```text
壁纸 → Noctalia 取色 → source_color → 方案指定的 Python 算法
     → 深浅模式完整 token → 颜色覆盖 → 宿主自定义配色 → 重载
```

取色调用 `noctalia theme --scheme m3-tonal-spot --both`，版本 2 方案只使用结果中的 `source_color`，其余宿主生成颜色不参与派生。图片完整读取并解码后缩小为 112×112 RGB；插件不额外生成预压缩图片。

`schemes/rainbow.py` 定义标准对比度（contrast=0）的完整 Rainbow 配方：六个 HCT 色板、逐角色深浅色调、悬停色，以及终端颜色选择、可读性、正常色与亮色的区分。`ROLES` 表逐项列出每个角色的 `(色板名, 深色色调, 浅色色调)`。算法调用 `color_math.py` / `color_math.cpp` 完成 HCT、sRGB、CAM16-UCS 坐标运算；所有角色选择和派生规则由 Python 方案执行。

宿主自定义配色格式保存 16 个基础角色和终端配色，其他角色由宿主展开。算法输出完整 token 用于映射和校验；最终界面受宿主固定配色格式约束，与直接使用内置 Rainbow 的部分派生角色可能有差异。

## 计算工具与依赖

需要 Python 3 与 `g++`（C++20）。颜色坐标运算工具从插件随附源码离线编译，构建产物缓存于 `$XDG_CACHE_HOME/noctalia/dynamic-colors/`，默认 `~/.cache/noctalia/dynamic-colors/`。缓存键包含全部 C++ 源码与头文件内容；首次生成或这些文件改变时构建，之后直接运行缓存工具。自定义 Python 算法文件的修改无需重编译工具。本机首次生成约 2.4 秒，其中构建和算法计算约 2.3 秒；常规生成耗时见诊断日志。

`vendor/material_color_utilities/` 保留 Google Material Color Utilities 的 Apache-2.0 许可；`vendor/noctalia/` 与派生的角色、终端代码保留 Noctalia 的 MIT 许可。源码与许可证随插件发布，生成器不下载依赖。

## 启用与选择配色

启用 `io.soloev/dynamic-colors` 后，service 根据取色显示器的壁纸生成 `generated`。在宿主主题设置中选择自定义配色 `generated`，或执行：

```sh
noctalia msg plugin io.soloev/dynamic-colors:service all apply
```

service 自动重载当前选中的 `generated`；用户选择其他配色时，service 更新生成文件并保留用户的选择。`apply` 显式选择并应用 `generated`；`regenerate` 强制重新生成。失败最多自动尝试三次，壁纸或方案改变、IPC 请求可重新触发。

取色显示器设置接受接口名；留空按名称排序选择首个已连接显示器。多屏环境中，只有取色显示器的壁纸参与配色生成。

## 添加壁纸变更 Hook

启用插件与配置 hook 是两个独立步骤。“开启轮询”默认打开，插件按检查间隔定时检查壁纸、方案与算法文件，默认间隔为 5 秒。关闭轮询时，启动和插件设置变化各检查一次，壁纸 Hook、`apply`、`regenerate` 仍可触发处理；直接编辑方案或算法文件后需手动发送 `regenerate` 或等待其他触发。Hook 将壁纸事件转发到插件，可以省去等待下一次轮询的时间。收到通知后仍有约 0.3～0.75 秒的合并等待，以及图片解码、配色生成、配置重载和约 400ms 的颜色过渡时间。

### 宿主设置界面

在 Noctalia 设置的 Hooks 页面找到壁纸变更（`wallpaper_changed`）项，填写以下命令：

```sh
noctalia msg plugin io.soloev/dynamic-colors:service all wallpaper-changed
```

该字段已有命令时，应通过下面的数组配置方式保留已有命令。service 是单实例入口，IPC 目标使用 `all`。命令无需传入壁纸路径，插件收到通知后查询取色显示器的壁纸。

### 配置文件

默认主配置文件为 `~/.config/noctalia/config.toml`。在已有 `[hooks]` 表中添加 `wallpaper_changed`；没有该表时创建一次。已有同名项时将插件命令合并到原有命令数组中，避免重复定义 TOML 表或键。

```toml
[hooks]
wallpaper_changed = [
  'noctalia msg plugin io.soloev/dynamic-colors:service all wallpaper-changed'
]
```

已有单条命令时，将其作为数组的一个元素保留。命令数组按顺序发起，插件不依赖其他 hook 命令的执行结果。

宿主设置与 `config-set` 写入状态目录下的 `settings.toml`；默认路径为 `~/.local/state/noctalia/settings.toml`，其中的同名设置优先于主配置。配置路径受 XDG 与 `NOCTALIA_CONFIG_HOME` / `NOCTALIA_STATE_HOME` 环境变量影响。主配置中的 hook 未生效时，应检查有效值：

```sh
noctalia msg config-get hooks.wallpaper_changed
```

如果已有状态目录覆盖项，应在同一覆盖项中合并命令。手动修改配置后可执行：

```sh
noctalia msg config-reload
```

### CLI 配置

确认有效 hook 为空时，可以通过以下命令保存插件 hook；该操作设置整个命令数组，已有命令需要一并列入参数中。

```sh
noctalia msg config-set hooks.wallpaper_changed '["noctalia msg plugin io.soloev/dynamic-colors:service all wallpaper-changed"]'
```

### 验证与移除

先确认插件 service 可以收到 IPC：

```sh
noctalia msg plugin io.soloev/dynamic-colors:service all wallpaper-changed
```

返回 `ok: dispatched 1` 表示通知已派发；壁纸输入没有变化时不会重复生成。这个检查验证 IPC 路由，不能证明宿主 hook 已配置。继续检查 `config-get` 的有效值，并切换取色显示器的壁纸，确认更新耗时。手动发送通知明显快于自然切换时，应重点检查 hook 配置；尚未配置 hook 时可将插件检查间隔临时设为 1 秒作对照。

停用或卸载插件时，从有效的 `wallpaper_changed` 配置中移除该插件命令，保留其他 hook 命令。

### 插件 API 边界

插件 API 提供壁纸路径查询、`onIpc`、子进程执行和文件访问，没有动态注册、注销宿主 hook 的专用接口，插件清单也没有 hook 声明。插件可以通过 `runAsync` 调用 `config-get` / `config-set` 管理持久化 hook 配置，但这属于全局配置修改，需要处理已有命令合并、去重、覆盖优先级和卸载清理。当前实现由用户配置 hook，插件负责接收通知与轮询补偿。

## 延迟诊断

切换壁纸前后执行以下命令，插件通过通知和 `dynamic-colors:` 日志显示诊断摘要：

```sh
noctalia msg plugin io.soloev/dynamic-colors:service all status
```

摘要包含运行代码版本、任务阶段 `phase`、收到的壁纸 hook 数量 `hooks`、距离最近一次通知的时间 `last_hook_age`、最近一次输入变化的检测来源 `detected_by`，以及最近一次生成尝试和重载请求的耗时。生成尝试可能被过期检查丢弃，`generation_ms` 不代表从 hook 到最终应用的总时长；日志中的 `discarded stale generation` 表示该次结果没有发布。计数从 service 加载开始，热重载或重新启用会重置。`status` 只报告状态，不触发生成或修改配色。

- 切换壁纸后 `hooks` 没有增加：通知未到达这个 service；检查有效 hook、命令执行结果、实例环境和入口名称。
- `hooks` 增加但日志为 `hook check found unchanged selected wallpaper and scheme`：通知到达时，取色显示器的输入与已生成结果一致；检查显示器选择及事件时序。
- `detected_by=poll`：最近一次输入变化由定时检查发现；结合 hook 计数与时间判断通知是否缺失或过早。
- `detected_by=hook`：最近一次输入变化由 hook 通知后的检查发现；结合生成和重载耗时定位后续等待。

生成日志中的 `elapsed_ms` 包含 Python 启动、Noctalia CLI、模板转换和结果回调；`noctalia_cli_ms` 是 helper 测量的宿主取色子进程耗时，`algorithm_ms` 是方案算法耗时（含首次构建），`helper_total_ms` 是 helper 内部总耗时。重载耗时只计算 IPC 请求返回时间，颜色过渡和外部应用模板完成时间独立计算。

Linux 默认日志可按插件前缀筛选：

```sh
rg 'dynamic-colors:' ~/.cache/noctalia/noctalia.log
```

日志路径受 `XDG_CACHE_HOME` 影响。宿主记录 hook 已发起不能单独证明插件已收到通知；以插件的 `hook received` 记录和计数作为接收证据。

## 自定义方案

将 `schemes/generated.json` 与 `schemes/rainbow.py` 复制到同一自选目录，在插件的“方案文件”设置中填写 JSON 路径。方案及算法属于输入，`palettes/generated.json` 属于自动生成输出，编辑输出会被后续生成覆盖。

版本 2 的方案通过 `algorithm` 指定 Python 文件。绝对路径和 `~/` 路径直接解析，相对路径以方案 JSON 所在目录为基准。

```json
{
  "version": 2,
  "algorithm": "rainbow.py",
  "overrides": {}
}
```

算法实现 `generate(source_color, colors)`，接收 `#RRGGBB` 主色及颜色坐标工具，返回 `{"dark": {...}, "light": {...}}` 两套 token。算法在生成器子进程中作为 Python 代码执行，报错或输出不完整时保留已发布配色。

默认 Rainbow 色板为：主色板色度 48，辅色板 16，第三色板色相偏移 60°、色度 24，中性色板及变体色度为 0，错误色板色相 25°、色度 84。每个颜色的色调直接在 `rainbow.py` 的 `ROLES` 中定义，例如：

```python
ROLES = {
  "primary": ("primary", 80, 40),
  "on_primary": ("primary", 20, 100),
  "primary_container": ("primary", 30, 90),
  "on_primary_container": ("primary", 90, 30),
  "surface": ("neutral", 6, 98),
  "on_surface": ("neutral", 90, 10),
  # 完整角色表见 rainbow.py；每个角色均由该表直接生成。
}
```

生成循环逐角色调用 `colors.tone(色板色相, 色板色度, 模式对应色调)`。修改表项即可改变该角色的生成规则。终端颜色同样在该算法文件内生成：从六个角色选择 ANSI 正常色，按背景选择亮色方向，使用 OKLCH 调整保证 4.5:1 对比度，通过 CAM16-UCS 距离避免颜色混淆，并生成终端前景、背景、光标和选区颜色。默认算法实现标准对比度 Rainbow，其他对比度或视觉风格通过编辑角色表与计算逻辑定义。

颜色坐标工具仅提供以下运算：

- `colors.hct(hex)`：返回 `(hue, chroma, tone)`。
- `colors.tone(hue, chroma, tone)`：返回 `#RRGGBB`。
- `colors.cam(hex)`：返回 CAM16-UCS 的 `(J*, a*, b*)`，用于计算色差。

工具通过一个持久子进程处理坐标请求并缓存结果。工具中没有角色名称、色板配方、深浅模式、终端规则或整套主题生成接口。方案可使用这些坐标运算，或自行实现颜色数学。

算法返回结果至少包含以下基础角色：`primary`、`on_primary`、`secondary`、`on_secondary`、`tertiary`、`on_tertiary`、`error`、`on_error`、`surface`、`on_surface`、`surface_container`、`on_surface_variant`、`outline_variant`、`shadow`、`hover`、`on_hover`，以及 `terminal_foreground`、`terminal_background`、`terminal_cursor`、`terminal_cursor_text`、`terminal_selection_fg`、`terminal_selection_bg` 和 `terminal_normal_<ANSI 色名>` / `terminal_bright_<ANSI 色名>`。ANSI 色名为 black、red、green、yellow、blue、magenta、cyan、white。

`overrides.dark` 和 `overrides.light` 对算法结果应用末端覆盖，接受基础角色与嵌套的 `terminal` 字段。颜色接受 `#RRGGBB` 或 `{{ colors.<角色>.<dark|light>.hex }}`。例如：

```json
{
  "version": 2,
  "algorithm": "rainbow.py",
  "overrides": {
    "dark": {
      "primary": "{{ colors.tertiary.dark.hex }}",
      "surface": "#121212",
      "terminal": { "cursor": "{{ colors.primary.dark.hex }}" }
    },
    "light": {}
  }
}
```

颜色引用使用算法输出，覆盖之间不互相依赖。模板采用 Matugen 风格的颜色引用子集，不提供表达式或过滤器；任意派生计算放在 Python 算法中。版本 1 方案接受 `base_scheme` 与 `overrides`，由宿主生成基础 token；版本 2 方案通过 `algorithm` 控制派生，不接受 `base_scheme`。

开启轮询时，service 检查壁纸、JSON 方案及其指定 Python 算法文件的路径、修改时间和大小。算法另行导入的其他文件不在检查范围内。修改时间使用固定基准比较，允许 1ms 内的时钟转换误差。关闭轮询或修改其他算法依赖时，通过以下命令触发：

```sh
noctalia msg plugin io.soloev/dynamic-colors:service all regenerate
```

## 人工验证

更新插件后停用再启用 service，使用 `status` 确认运行代码版本与插件版本一致；磁盘文件和插件列表的版本不代表后台 service 已重载。

1. 启用插件后，确认主题列表中出现 `generated`，并选中它。
2. 按上述步骤配置 hook，通过 `config-get` 确认有效值包含插件命令。
3. 切换取色显示器的两张不同壁纸，确认配色随壁纸更新；快速连续切换时，最终配色对应最后一张。
4. 切换深浅模式，确认界面和终端模板使用对应配色。
5. 复制方案和算法，将 `rainbow.py` 的 `ROLES["primary"]` 改为 `("primary", 70, 50)`，或在 JSON 覆盖中将深色 `primary` 改为 `#ff0000`，开启轮询时确认检查间隔内更新；关闭轮询时发送 `regenerate` 后确认更新。输入非法颜色时确认保留已有配色。
6. 关闭轮询，确认等待超过检查间隔不会自行发现文件变化，壁纸 Hook 和 `regenerate` 仍可触发生成；重新开启后确认定时检查恢复。
7. 选择其他内置主题，再换壁纸，确认主题选择被保留；发送 `apply` 后恢复 `generated`。
