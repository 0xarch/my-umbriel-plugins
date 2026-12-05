# Dynamic Colors

## 工作流程

`service.luau` 管理壁纸与方案文件检查、hook IPC、任务合并、过期结果丢弃、重试和主题应用。`generate.py` 在子进程中调用 `noctalia theme --scheme m3-rainbow --both`，渲染方案并生成经过校验的暂存文件。service 将当前任务的结果原子重命名为 Noctalia 配置目录下的 `palettes/generated.json`。

图片处理由 Noctalia CLI 完成：完整读取并解码原图，缩小为 112×112 RGB，再进行取色。插件不额外生成预压缩图片。宿主的自定义配色格式保存 16 个基础角色和终端配色，其余角色由宿主展开；与直接选择内置 M3 Rainbow 的全部派生角色可能有差异。

## 启用与选择配色

启用 `io.soloev/dynamic-colors` 后，service 根据取色显示器的壁纸生成 `generated`。在宿主主题设置中选择自定义配色 `generated`，或执行：

```sh
noctalia msg plugin io.soloev/dynamic-colors:service all apply
```

service 自动重载当前选中的 `generated`；用户选择其他配色时，service 更新生成文件并保留用户的选择。`apply` 显式选择并应用 `generated`；`regenerate` 强制重新生成。失败最多自动尝试三次，壁纸或方案改变、IPC 请求可重新触发。

取色显示器设置接受接口名；留空按名称排序选择首个已连接显示器。多屏环境中，只有取色显示器的壁纸参与配色生成。

## 添加壁纸变更 Hook

启用插件与配置 hook 是两个独立步骤。“开启轮询”默认打开，插件按检查间隔定时检查壁纸与方案文件，默认间隔为 5 秒。关闭轮询时，启动和插件设置变化各检查一次，壁纸 Hook、`apply`、`regenerate` 仍可触发处理；直接编辑方案文件后需手动发送 `regenerate` 或等待其他触发。Hook 将壁纸事件转发到插件，可以省去等待下一次轮询的时间。收到通知后仍有约 0.3～0.75 秒的合并等待，以及图片解码、配色生成、配置重载和约 400ms 的颜色过渡时间。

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

生成日志中的 `elapsed_ms` 包含 Python 启动、Noctalia CLI、模板转换和结果回调；`noctalia_cli_ms` 是 helper 测量的 Noctalia 子进程耗时，`helper_total_ms` 是 helper 内部总耗时。重载耗时只计算 IPC 请求返回时间，颜色过渡和外部应用模板完成时间独立计算。

Linux 默认日志可按插件前缀筛选：

```sh
rg 'dynamic-colors:' ~/.cache/noctalia/noctalia.log
```

日志路径受 `XDG_CACHE_HOME` 影响。宿主记录 hook 已发起不能单独证明插件已收到通知；以插件的 `hook received` 记录和计数作为接收证据。

## 自定义方案

将 `schemes/generated.json` 复制到自选位置，在插件的“方案文件”设置中填写路径。方案文件属于输入模板，`palettes/generated.json` 属于自动生成输出，编辑输出会被后续生成覆盖。

方案 `version` 为 1；`base_scheme` 接受宿主内置生成方案名称，默认 `m3-rainbow`。`overrides.dark` 与 `overrides.light` 覆盖宿主自定义配色的基础角色或嵌套 `terminal` 字段；未指定字段继承基础方案。颜色接受 `#RRGGBB` 或 `{{ colors.<角色>.<dark|light>.hex }}`，支持引用另一模式的基础 token。终端 token 可用 `terminal_normal_red`、`terminal_foreground` 等名称引用。

```json
{
  "version": 1,
  "base_scheme": "m3-rainbow",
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

模板采用 Matugen 风格的颜色引用子集，不提供表达式、过滤器或任意代码执行。所有引用使用基础生成结果，覆盖之间不互相依赖。非法字段、缺失 token、非十六进制颜色或生成失败会保留上一次生成文件。

开启轮询时，service 定时检查壁纸路径、文件修改时间与大小，以及方案文件修改时间与大小。文件修改时间使用固定基准比较，允许 1ms 内的时钟转换误差；基准只在确认变化后更新。相同路径、大小且修改时间差不超过 1ms 的内容替换可通过 `regenerate` 手动触发：

```sh
noctalia msg plugin io.soloev/dynamic-colors:service all regenerate
```

## 人工验证

更新插件后停用再启用 service，使用 `status` 确认运行代码版本与插件版本一致；磁盘文件和插件列表的版本不代表后台 service 已重载。

1. 启用插件后，确认主题列表中出现 `generated`，并选中它。
2. 按上述步骤配置 hook，通过 `config-get` 确认有效值包含插件命令。
3. 切换取色显示器的两张不同壁纸，确认配色随壁纸更新；快速连续切换时，最终配色对应最后一张。
4. 切换深浅模式，确认界面和终端模板使用对应配色。
5. 复制并编辑方案，将深色 `primary` 改为 `#ff0000`，开启轮询时确认检查间隔内更新；关闭轮询时发送 `regenerate` 后确认更新。输入非法颜色时确认保留已有配色。
6. 关闭轮询，确认等待超过检查间隔不会自行发现文件变化，壁纸 Hook 和 `regenerate` 仍可触发生成；重新开启后确认定时检查恢复。
7. 选择其他内置主题，再换壁纸，确认主题选择被保留；发送 `apply` 后恢复 `generated`。
