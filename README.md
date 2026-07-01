# BiliPlaylistDL - B站播放列表下载工具

B站视频播放列表批量下载工具，支持完整播放列表下载和简易批量下载两种模式。

## 功能特点

### 完整版 (bilibili_downloader.ps1)
- ✅ 从 B站 API JSON 数据解析播放列表结构
- ✅ 支持多章节、多视频的层级结构
- ✅ 自动创建规范的目录结构（章节/视频）
- ✅ 断点续传（通过 info.json 判断是否已下载）
- ✅ 自动创建软链接，方便视频播放
- ✅ 详细的下载进度和统计信息

### 简化版 (simple_bilibili_downloader.ps1)
- ✅ 批量下载 B站视频
- ✅ 支持从文件或数组加载 BV 号列表
- ✅ 自动去重，避免重复下载
- ✅ 自动创建软链接
- ✅ 下载失败自动重试
- ✅ 详细的下载统计

## 依赖要求

### 必需依赖
1. **PowerShell 5.0+** 或 **PowerShell Core 6+**
   - Windows 通常已内置
   - Linux/macOS 需要安装：https://docs.microsoft.com/powershell/

2. **BBDown** - B站视频下载工具
   - 项目地址：https://github.com/nilaoda/BBDown
   - 下载后放到系统 PATH 中，或放在脚本同级目录

### 可选依赖
- **BBDown 登录信息**（下载高清视频需要登录）

## 安装步骤

1. 克隆或下载本仓库
2. 安装 BBDown 并确保可在命令行中调用
3. 准备 B站视频的 BV 号或播放列表 JSON 数据

## 使用方法

### 1. 完整版 - 播放列表下载

适用于下载 B站合集、播放列表等结构化内容。

#### 步骤 1：获取播放列表 JSON 数据

1. 打开浏览器，访问 B站播放列表页面
2. 按 F12 打开开发者工具
3. 切换到"网络"(Network) 标签
4. 刷新页面
5. 搜索 `view/detail` 接口
6. 复制响应内容，保存为 JSON 文件（如 `playlist.json`）

#### 步骤 2：运行脚本

```powershell
# 基本用法
.\bilibili_downloader.ps1 -JsonPath ".\data\playlist.json"

# 指定输出目录
.\bilibili_downloader.ps1 -JsonPath ".\data\playlist.json" -OutputDir "D:\Downloads\Bilibili"

# 使用相对路径
.\bilibili_downloader.ps1 -JsonPath ".\data\demo.json" -OutputDir ".\downloads"
```

#### 输出目录结构

```
输出目录/
├── 章节1名称/
│   ├── 001.BV1234567890.视频标题1/
│   │   ├── info.json
│   │   └── video.mp4
│   ├── 002.BV0987654321.视频标题2/
│   │   └── ...
│   ├── 001.视频标题1.mp4 -> 软链接
│   └── 002.视频标题2.mp4 -> 软链接
└── 章节2名称/
    └── ...
```

### 2. 简化版 - 批量下载

适用于快速下载多个独立的 B站视频。

#### 方法 1：使用默认列表

直接运行脚本，使用内置的默认 BV 号列表：

```powershell
.\simple_bilibili_downloader.ps1
```

#### 方法 2：从文件加载 BV 号

创建包含 BV 号的文件（如 `bv_list.txt`）：

```
BV1JPZXYPEM7
BV17dZ1YLEeL
https://www.bilibili.com/video/BV19JfKY8Em1
BV1idZFYmE1S
```

运行脚本：

```powershell
.\simple_bilibili_downloader.ps1 -BvListFile ".\bv_list.txt"
```

#### 方法 3：指定输出目录

```powershell
# 使用绝对路径
.\simple_bilibili_downloader.ps1 -OutputDir "D:\Downloads\Bilibili"

# 使用相对路径
.\simple_bilibili_downloader.ps1 -OutputDir ".\downloads"
```

#### 方法 4：修改脚本内的默认列表

编辑 `simple_bilibili_downloader.ps1`，修改 `$DefaultBvList` 变量：

```powershell
$DefaultBvList = @(
    "BV1JPZXYPEM7",
    "BV17dZ1YLEeL",
    # 添加更多 BV 号...
)
```

#### 输出目录结构

```
输出目录/
├── BV1JPZXYPEM7/
│   └── BV1JPZXYPEM7_视频标题.mp4
├── BV17dZ1YLEeL/
│   └── BV17dZ1YLEeL_视频标题.mkv
├── BV1JPZXYPEM7_视频标题.mp4 -> 软链接
└── BV17dZ1YLEeL_视频标题.mkv -> 软链接
```

## 参数说明

### bilibili_downloader.ps1

| 参数 | 必需 | 说明 | 示例 |
|------|------|------|------|
| `-JsonPath` | 否* | JSON 文件路径 | `".\data\demo.json"` |
| `-OutputDir` | 否 | 输出目录 | `".\downloads"` |

*注：如果不提供 JsonPath，默认使用 `./data/demo.json`

### simple_bilibili_downloader.ps1

| 参数 | 必需 | 说明 | 示例 |
|------|------|------|------|
| `-OutputDir` | 否 | 输出目录 | `"./downloads"` |
| `-BvListFile` | 否 | BV 号列表文件 | `".\bv_list.txt"` |

## 高级用法

### 在 PowerShell 脚本中调用

#### 完整版

```powershell
# 加载脚本
. .\bilibili_downloader.ps1

# 创建下载器实例
$downloader = [BilibiliDownloader]::new(".\data\playlist.json")

# 设置输出目录
$downloader.SetOutputDirectory(".\downloads")

# 准备下载
$downloader.Prepare()

# 显示信息
$downloader.ShowInfo()

# 开始下载
$downloader.Download()
```

#### 简化版

```powershell
# 从数组加载 BV 号
$bvList = @("BV1E3Jg65EC6", "BV1iTjM6tEso")
$downloader = [SimpleDownloader]::new()
$downloader.LoadBvList($bvList)
$downloader.DownloadAll()

# 从文件加载 BV 号
$downloader = [SimpleDownloader]::new("D:\Downloads")
$downloader.LoadBvListFromFile("bv_list.txt")
$downloader.DownloadAll()
```

## 注意事项

1. **BBDown 依赖**：确保 BBDown 已正确安装并在 PATH 中
2. **登录信息**：下载高清视频需要 BBDown 登录（运行 `BBDown login`）
3. **文件权限**：确保对输出目录有写入权限
4. **软链接权限**：
   - Windows：需要管理员权限或开发者模式
   - Linux/macOS：通常不需要特殊权限
5. **网络稳定**：下载大文件需要稳定的网络连接
6. **磁盘空间**：确保有足够的磁盘空间存储视频

## 常见问题

### Q: 如何获取播放列表的 JSON 数据？
A: 参考"完整版 - 步骤 1"的说明，使用浏览器开发者工具获取。

### Q: 下载失败怎么办？
A: 
1. 检查 BBDown 是否正常工作（运行 `BBDown --version`）
2. 检查网络连接
3. 查看错误信息，确认 BV 号是否正确
4. 尝试单独下载失败的视频

### Q: 如何跳过已下载的视频？
A: 
- 完整版：通过检查 `info.json` 文件自动跳过
- 简化版：通过检查目标目录是否存在自动跳过

### Q: 如何下载高清视频？
A: 使用 BBDown 登录功能：
```bash
BBDown login
```

### Q: 软链接创建失败？
A: 
- Windows：以管理员身份运行 PowerShell，或开启开发者模式
- Linux/macOS：检查文件权限

## 许可证

MIT License

## 贡献

欢迎提交 Issue 和 Pull Request！

## 致谢

- [BBDown](https://github.com/nilaoda/BBDown) - 优秀的 B站视频下载工具
- B站 - 提供丰富的视频内容

---

**免责声明**：本工具仅供学习和个人使用，请遵守相关法律法规和 B站用户协议。
