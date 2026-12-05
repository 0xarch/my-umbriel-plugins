# Dynamic Colors

`service.luau` 管理壁纸与方案文件检查、hook IPC、任务合并、过期结果丢弃、重试和主题应用。`generate.py` 在子进程中调用 `noctalia theme --scheme m3-rainbow --both`，渲染方案并生成经过校验的暂存文件。service 将当前任务的结果原子重命名为 Noctalia 配置目录下的 `palettes/0xarch.json`。

宿主的自定义配色格式只保存 16 个基础角色和终端配色，其余角色由宿主展开。生成结果使用这个格式，因此与直接选择内置 M3 Rainbow 的全部派生角色可能有差异。

## 使用

启用 `io.soloev/dynamic-colors` 后，service 根据取色显示器的壁纸生成 `0xarch`。在宿主主题设置中选择自定义配色 `0xarch`，或执行：

```sh
noctalia msg plugin io.soloev/dynamic-colors:service all apply
```

service 自动重载当前选中的 `0xarch`；用户选择其他配色时，service 更新生成文件并保留用户的选择。`apply` 显式选择并应用 `0xarch`；`regenerate` 强制重新生成。失败最多自动尝试三次，壁纸或方案改变、IPC 请求可重新触发。

取色显示器设置接受接口名；留空按名称排序选择首个已连接显示器。service 定时检查壁纸路径、文件修改时间与大小，以及方案文件修改时间与大小。相同路径、修改时间和大小的内容替换可通过 `regenerate` 手动触发。

可在宿主配置的已有 `[hooks]` 中合并以下命令，壁纸事件会触发即时检查。轮询独立工作，hook 无需作为启用前提。

```toml
[hooks]
wallpaper_changed = [
  'noctalia msg plugin io.soloev/dynamic-colors:service all wallpaper-changed'
]
```

## 自定义方案

将 `schemes/0xarch.json` 复制到自选位置，在插件的“方案文件”设置中填写路径。方案文件属于输入模板，`palettes/0xarch.json` 属于自动生成输出，编辑输出会被后续生成覆盖。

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

## 人工验证

1. 启用插件后，确认主题列表中出现 `0xarch`，并选中它。
2. 切换两张不同壁纸，确认配色随壁纸更新；快速连续切换时，最终配色对应最后一张。
3. 切换深浅模式，确认界面和终端模板使用对应配色。
4. 复制并编辑方案，将深色 `primary` 改为 `#ff0000`，确认检查间隔内更新；输入非法颜色时确认保留已有配色。
5. 选择其他内置主题，再换壁纸，确认主题选择被保留；发送 `apply` 后恢复 `0xarch`。
