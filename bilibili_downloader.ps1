[CmdletBinding()]
param(
    [Parameter(Mandatory=$false, HelpMessage="JSON 文件路径")]
    [string]$JsonPath,
    
    [Parameter(Mandatory=$false, HelpMessage="输出目录")]
    [string]$OutputDir
)

# B站播放列表下载脚本# 使用 class 组织处理逻辑，以下载为核心目标
# 列表的信息通过 https://api.bilibili.com/x/web-interface/wbi/view/detail 获取获取 (chrome f12 ， 网络)

$ErrorActionPreference = "Stop"

class BilibiliDownloader {
    # 属性
    [string]$JsonFilePath
    [object]$JsonData
    [object]$PlaylistInfo
    [string]$OutputDirectory
    [bool]$IsPrepared
    
    # 构造函数
    BilibiliDownloader() {
        $this.Init()
    }
    
    BilibiliDownloader([string]$jsonFilePath) {
        $this.Init()
        $this.JsonFilePath = $jsonFilePath
    }
    
    # 初始化
    hidden [void] Init() {
        $this.JsonData = $null
        $this.PlaylistInfo = $null
        $this.IsPrepared = $false
        $this.OutputDirectory = $null  # 留到 Prepare() 中根据 JSON 文件路径计算默认值
    }
    
    # 步骤1：加载 JSON 文件
    hidden [bool] LoadJsonFile() {
        return $this.LoadJsonFile($this.JsonFilePath)
    }
    
    hidden [bool] LoadJsonFile([string]$jsonFilePath) {
        try {
            # 检查文件是否存在
            if (-not (Test-Path $jsonFilePath)) {
                Write-Error "文件不存在: $jsonFilePath"
                return $false
            }
            
            # 读取并解析 JSON 文件
            Write-Host "正在加载 JSON 文件: $jsonFilePath" -ForegroundColor Cyan
            $jsonContent = Get-Content -Path $jsonFilePath -Raw -Encoding UTF8
            $this.JsonData = $jsonContent | ConvertFrom-Json
            
            # 检查 API 响应是否成功
            if ($this.JsonData.code -ne 0) {
                Write-Error "API 返回错误: $($this.JsonData.message)"
                return $false
            }
            
            Write-Host "✓ JSON 文件加载成功" -ForegroundColor Green
            return $true
        }
        catch {
            Write-Error "加载 JSON 文件失败: $_"
            return $false
        }
    }
    
    # 步骤2：解析播放列表信息（为下载做准备）
    hidden [void] ParsePlaylistInfo() {
        if ($null -eq $this.JsonData) {
            throw "JSON 数据为空，请先调用 LoadJsonFile()"
        }
        
        try {
            $data = $this.JsonData.data
            $view = $data.View
            $ugcSeason = $view.ugc_season
            
            # 构建播放列表数据对象（包含下载所需的所有信息）
            $this.PlaylistInfo = [PSCustomObject]@{
                # 基本信息
                Title = $ugcSeason.title
                Bvid = $view.bvid
                Aid = $view.aid
                SeasonId = $ugcSeason.id
                
                # 作者信息
                OwnerName = $view.owner.name
                OwnerMid = $view.owner.mid
                
                # 下载相关配置
                OutputDir = $this.OutputDirectory
                DownloadList = @()  # 待下载列表
                
                # 多层级结构：Sections -> Episodes
                Sections = @()
            }
            
            # 解析 sections 和 episodes
            $globalEpisodeIndex = 0
            foreach ($section in $ugcSeason.sections) {
                # 创建 section 对象
                $sectionInfo = [PSCustomObject]@{
                    Id = $section.id
                    Title = $section.title
                    Type = $section.type
                    Episodes = @()
                }
                
                # 解析该 section 下的所有 episodes
                $episodeIndex = 0
                foreach ($episode in $section.episodes) {
                    $episodeIndex++
                    $globalEpisodeIndex++
                    
                    # 创建 episode 对象，包含用户需要的 5 个信息
                    $episodeInfo = [PSCustomObject]@{
                        # 1. 父节点的 title
                        SectionTitle = $section.title
                        
                        # 2. title 作为名称保存
                        Title = $episode.title
                        
                        # 3. bvid 用来下载使用
                        Bvid = $episode.bvid
                        
                        # 4. 整个 episode 的字符串结构，用来保存使用
                        EpisodeData = $episode | ConvertTo-Json -Depth 20
                        
                        # 5. 在 section 中的序号（自动生成，非读取值）
                        IndexInSection = $episodeIndex
                        GlobalIndex = $globalEpisodeIndex
                        
                        # 其他有用信息
                        Aid = $episode.aid
                        Cid = $episode.cid
                        Duration = $episode.arc.duration
                        ViewCount = $episode.arc.stat.view
                        LikeCount = $episode.arc.stat.like
                        
                        # 下载状态
                        Status = "Pending"  # Pending, Downloading, Completed, Failed
                        OutputPath = $null
                    }
                    
                    $sectionInfo.Episodes += $episodeInfo
                    $this.PlaylistInfo.DownloadList += $episodeInfo
                }
                
                $this.PlaylistInfo.Sections += $sectionInfo
            }
            
            $totalEpisodes = ($this.PlaylistInfo.Sections | ForEach-Object { $_.Episodes.Count } | Measure-Object -Sum).Sum
            Write-Host "✓ 播放列表解析成功，共 $($this.PlaylistInfo.Sections.Count) 个章节，$totalEpisodes 个视频" -ForegroundColor Green
        }
        catch {
            throw "解析播放列表失败: $_"
        }
    }
    
    # 准备下载（整合加载和解析步骤）
    [bool] Prepare() {
        Write-Host "`n========== 准备下载 ==========" -ForegroundColor Magenta
        
        # 步骤1：加载 JSON
        if (-not $this.LoadJsonFile()) {
            return $false
        }
        
        # 步骤2：解析播放列表
        try {
            $this.ParsePlaylistInfo()
        }
        catch {
            Write-Error $_
            return $false
        }
        
        # 设置默认输出目录（如果未设置）
        if (-not $this.OutputDirectory) {
            $resolvedPath = Resolve-Path $this.JsonFilePath
            $jsonDir = Split-Path -Parent $resolvedPath.Path
            $this.OutputDirectory = Join-Path $jsonDir "videos"
            Write-Host "输出目录未指定，使用默认: $($this.OutputDirectory)" -ForegroundColor Yellow
        }
        
        # 创建输出目录
        if (-not (Test-Path $this.OutputDirectory)) {
            New-Item -ItemType Directory -Path $this.OutputDirectory -Force | Out-Null
            Write-Host "✓ 创建输出目录: $($this.OutputDirectory)" -ForegroundColor Green
        }
        
        # 更新 PlaylistInfo 中的输出目录
        if ($null -ne $this.PlaylistInfo) {
            $this.PlaylistInfo.OutputDir = $this.OutputDirectory
        }
        
        $this.IsPrepared = $true
        Write-Host "✓ 下载准备完成" -ForegroundColor Green
        return $true
    }
    
    # 显示播放列表信息
    [void] ShowInfo() {
        if ($null -eq $this.PlaylistInfo) {
            Write-Warning "播放列表数据为空，请先调用 Prepare()"
            return
        }
        
        Write-Host "`n========== 播放列表信息 ==========" -ForegroundColor Yellow
        Write-Host "标题: $($this.PlaylistInfo.Title)"
        Write-Host "BV号: $($this.PlaylistInfo.Bvid)"
        Write-Host "AV号: $($this.PlaylistInfo.Aid)"
        Write-Host "UP主: $($this.PlaylistInfo.OwnerName) (MID: $($this.PlaylistInfo.OwnerMid))"
        Write-Host "输出目录: $($this.OutputDirectory)"
        
        $totalEpisodes = ($this.PlaylistInfo.Sections | ForEach-Object { $_.Episodes.Count } | Measure-Object -Sum).Sum
        Write-Host "章节数量: $($this.PlaylistInfo.Sections.Count)"
        Write-Host "视频总数: $totalEpisodes"
        
        # 显示多层级结构
        Write-Host "`n---------- 播放列表结构 ----------" -ForegroundColor Cyan
        
        $sectionIndex = 0
        foreach ($section in $this.PlaylistInfo.Sections) {
            $sectionIndex++
            Write-Host "`n[$sectionIndex] $($section.Title) (共 $($section.Episodes.Count) 个视频)" -ForegroundColor Magenta
            
            $episodeIndex = 0
            foreach ($episode in $section.Episodes) {
                $episodeIndex++
                $duration = [TimeSpan]::FromSeconds($episode.Duration)
                $durationStr = "{0:hh\:mm\:ss}" -f $duration
                
                $statusColor = switch ($episode.Status) {
                    "Completed" { "Green" }
                    "Failed" { "Red" }
                    "Downloading" { "Yellow" }
                    default { "White" }
                }
                
                $statusSymbol = switch ($episode.Status) {
                    "Completed" { "✓" }
                    "Failed" { "✗" }
                    "Downloading" { "↓" }
                    default { "○" }
                }
                
                Write-Host ("    {0}. [{1}] {2} [{3}] - {4}" -f $episodeIndex, $episode.Bvid, $episode.Title, $durationStr, $episode.Status) -ForegroundColor $statusColor
            }
        }
        
        Write-Host "`n===================================`n" -ForegroundColor Yellow
    }
    
    # 步骤3：下载视频（待实现）
    [void] Download() {
        if (-not $this.IsPrepared) {
            Write-Error "请先调用 Prepare() 准备下载"
            retunr
        }
        
        Write-Host "`n========== 开始下载 ==========" -ForegroundColor Magenta
        Write-Warning "下载功能待实现"
        
        # TODO: 实现下载逻辑
        # 1. 遍历 DownloadList
        # 2. 调用下载工具（如 yt-dlp 或 bilibili-api）
        # 3. 更新下载状态
        # 4. 显示进度
        
        $this.ShowInfo()
    }
    
    # 设置输出目录
    [void] SetOutputDirectory([string]$path) {
        $this.OutputDirectory = $path
        if ($null -ne $this.PlaylistInfo) {
            $this.PlaylistInfo.OutputDir = $path
        }
    }
    
    # 获取播放列表数据
    [object] GetPlaylistInfo() {
        return $this.PlaylistInfo
    }
}

# 主程序入口
function Main {
    param(
        [Parameter(Mandatory=$true, HelpMessage="JSON 文件路径")]
        [string]$JsonPath,
        
        [Parameter(Mandatory=$false, HelpMessage="输出目录")]
        [string]$OutputDir
    )
    
    Write-Host "========== B站播放列表下载工具 ==========" -ForegroundColor Magenta
    
    # 创建下载器实例
    $downloader = [BilibiliDownloader]::new($JsonPath)
    
    # 设置输出目录（为空时使用默认值）
    $downloader.SetOutputDirectory($OutputDir)
    
    # 准备下载（加载 JSON + 解析播放列表）
    $prepareResult = $downloader.Prepare()
    if (-not $prepareResult) {
        Write-Error "准备下载失败，程序退出"
        exit 1
    }
    
    # 显示播放列表信息
    $downloader.ShowInfo()
    
    # 开始下载（目前是占位符）
    $downloader.Download()
    
    Write-Host "处理完成！" -ForegroundColor Green
}

$JsonPath
$OutputDir


if(-not $JsonPath){
    $JsonPath = "./data/demo.json"
    Write-Host "未提供 JsonPath 参数，使用默认测试文件: $($JsonPath)" -ForegroundColor Yellow
}

Main -JsonPath $JsonPath -OutputDir $OutputDir
