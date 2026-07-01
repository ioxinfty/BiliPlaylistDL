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

# 设置当前目录为脚本所在目录
$scriptDir = $PSScriptRoot
if ($scriptDir) {
    Set-Location $scriptDir
    Write-Host "脚本目录: $scriptDir" -ForegroundColor Cyan
}

# 辅助函数：清理文件名，移除非法字符
function Get-SafeFileName {
    param(
        [string]$Name
    )
    
    if ([string]::IsNullOrEmpty($Name)) {
        return "unnamed"
    }
    
    # 替换 Windows 和 Linux 下的非法文件名字符
    $invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
    $safeName = $Name
    
    foreach ($char in $invalidChars) {
        $safeName = $safeName.Replace($char, '_')
    }
    
    # 替换一些其他可能有问题的字符
    $safeName = $safeName.Replace(' ', '_')
    $safeName = $safeName.Replace(':', '_')
    $safeName = $safeName.Replace('?', '_')
    $safeName = $safeName.Replace('*', '_')
    $safeName = $safeName.Replace('|', '_')
    $safeName = $safeName.Replace('<', '_')
    $safeName = $safeName.Replace('>', '_')
    $safeName = $safeName.Replace('"', '_')
    $safeName = $safeName.Replace('/', '_')
    $safeName = $safeName.Replace('\', '_')
    
    # 限制文件名长度（避免路径过长）
    if ($safeName.Length -gt 100) {
        $safeName = $safeName.Substring(0, 100)
    }
    
    return $safeName
}



# 数据结构定义

# 视频信息类
class EpisodeInfo {
    # 属性
    [string]$SectionTitle    # 父节点的 title
    [string]$Title           # title 作为名称保存
    [string]$Bvid            # bvid 用来下载使用
    [string]$EpisodeData     # 整个 episode 的字符串结构，用来保存使用
    [int]$IndexInSection     # 在 section 中的序号
    [int]$GlobalIndex        # 全局序号
    [string]$Aid             # AV号
    [string]$Cid             # CID
    [int]$Duration           # 时长（秒）
    [int]$ViewCount          # 播放量
    [int]$LikeCount          # 点赞数
    [string]$OutputPath      # 输出路径
    
    # 构造函数
    EpisodeInfo() {
        $this.SectionTitle = ""
        $this.Title = ""
        $this.Bvid = ""
        $this.EpisodeData = ""
        $this.IndexInSection = 0
        $this.GlobalIndex = 0
        $this.Aid = ""
        $this.Cid = ""
        $this.Duration = 0
        $this.ViewCount = 0
        $this.LikeCount = 0
        $this.OutputPath = ""
    }
}

# 章节信息类
class SectionInfo {
    # 属性
    [string]$Id
    [string]$Title
    [string]$Type
    [System.Collections.Generic.List[EpisodeInfo]]$Episodes
    
    # 构造函数
    SectionInfo() {
        $this.Id = ""
        $this.Title = ""
        $this.Type = ""
        $this.Episodes = [System.Collections.Generic.List[EpisodeInfo]]::new()
    }
}

# 播放列表信息类
class PlaylistInfo {
    # 属性
    [string]$Title           # 播放列表标题
    [string]$Bvid            # 主视频 BV号
    [string]$Aid             # 主视频 AV号
    [string]$SeasonId        # 合集 ID
    [string]$OwnerName       # UP主名称
    [string]$OwnerMid        # UP主 MID
    [string]$OutputDir       # 输出目录
    [System.Collections.Generic.List[EpisodeInfo]]$DownloadList  # 待下载列表
    [System.Collections.Generic.List[SectionInfo]]$Sections       # 章节列表
    
    # 构造函数
    PlaylistInfo() {
        $this.Title = ""
        $this.Bvid = ""
        $this.Aid = ""
        $this.SeasonId = ""
        $this.OwnerName = ""
        $this.OwnerMid = ""
        $this.OutputDir = ""
        $this.DownloadList = [System.Collections.Generic.List[EpisodeInfo]]::new()
        $this.Sections = [System.Collections.Generic.List[SectionInfo]]::new()
    }
}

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
    
    # 格式化序号为 3 位数字（统一方法）
    hidden [string] GetFormattedIndex([int]$index) {
        return $index.ToString("000")
    }
    
    # 步骤1：加载 JSON 文件
    hidden [bool] LoadJsonFile() {
        return $this.LoadJsonFile($this.JsonFilePath)
    }
    
    hidden [bool] LoadJsonFile([string]$jsonFilePath) {
        try {
            # 检查文件是否存在（使用 -LiteralPath 处理特殊字符）
            if (-not (Test-Path -LiteralPath $jsonFilePath)) {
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
            
            # 构建播放列表数据对象（使用明确的类）
            $this.PlaylistInfo = [PlaylistInfo]::new()
            $this.PlaylistInfo.Title = $ugcSeason.title
            $this.PlaylistInfo.Bvid = $view.bvid
            $this.PlaylistInfo.Aid = $view.aid
            $this.PlaylistInfo.SeasonId = $ugcSeason.id
            $this.PlaylistInfo.OwnerName = $view.owner.name
            $this.PlaylistInfo.OwnerMid = $view.owner.mid
            $this.PlaylistInfo.OutputDir = $this.OutputDirectory
            
            # 解析 sections 和 episodes
            $globalEpisodeIndex = 0
            foreach ($section in $ugcSeason.sections) {
                # 创建 section 对象（使用明确的类）
                $sectionInfo = [SectionInfo]::new()
                $sectionInfo.Id = $section.id
                $sectionInfo.Title = $section.title
                $sectionInfo.Type = $section.type
                
                # 解析该 section 下的所有 episodes
                $episodeIndex = 0
                foreach ($episode in $section.episodes) {
                    $episodeIndex++
                    $globalEpisodeIndex++
                    
                    # 创建 episode 对象（使用明确的类）
                    $episodeInfo = [EpisodeInfo]::new()
                    
                    # 1. 父节点的 title
                    $episodeInfo.SectionTitle = $section.title
                    
                    # 2. title 作为名称保存
                    $episodeInfo.Title = $episode.title
                    
                    # 3. bvid 用来下载使用
                    $episodeInfo.Bvid = $episode.bvid
                    
                    # 4. 整个 episode 的字符串结构，用来保存使用
                    $episodeInfo.EpisodeData = $episode | ConvertTo-Json -Depth 20
                    
                    # 5. 在 section 中的序号（自动生成，非读取值）
                    $episodeInfo.IndexInSection = $episodeIndex
                    $episodeInfo.GlobalIndex = $globalEpisodeIndex
                    
                    # 其他有用信息
                    $episodeInfo.Aid = $episode.aid
                    $episodeInfo.Cid = $episode.cid
                    $episodeInfo.Duration = $episode.arc.duration
                    $episodeInfo.ViewCount = $episode.arc.stat.view
                    $episodeInfo.LikeCount = $episode.arc.stat.like
                    
                    # 添加到 section 和下载列表
                    $sectionInfo.Episodes.Add($episodeInfo)
                    $this.PlaylistInfo.DownloadList.Add($episodeInfo)
                }
                
                $this.PlaylistInfo.Sections.Add($sectionInfo)
            }
            
            $totalEpisodes = ($this.PlaylistInfo.Sections | ForEach-Object { $_.Episodes.Count } | Measure-Object -Sum).Sum
            Write-Host "✓ 播放列表解析成功，共 $($this.PlaylistInfo.Sections.Count) 个章节，$totalEpisodes 个视频" -ForegroundColor Green
        }
        catch {
            Write-Error "解析播放列表时发生错误:"
            Write-Error "错误信息: $($_.Exception.Message)"
            Write-Error "错误位置: $($_.InvocationInfo.ScriptLineNumber) 行"
            Write-Error "错误详情: $_"
            throw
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
            $this.OutputDirectory = $jsonDir
            Write-Host "输出目录未指定，使用默认: $($this.OutputDirectory)" -ForegroundColor Yellow
        }
        
        # 创建输出目录
        if (-not (Test-Path -LiteralPath $this.OutputDirectory)) {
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
                
                # 通过检查 info.json 文件判断视频是否已下载（使用类方法）
                $safeSectionTitle = Get-SafeFileName $section.Title
                $safeEpisodeTitle = Get-SafeFileName $episode.Title
                # 使用统一方法格式化序号为 3 位数字
                $formattedIndex = $this.GetFormattedIndex($episode.IndexInSection)
                $episodeDirName = "$($formattedIndex).$($episode.Bvid).$($safeEpisodeTitle)"
                $episodeDir = Join-Path $this.OutputDirectory $safeSectionTitle $episodeDirName
                $isDownloaded = $this.IsEpisodeAlreadyDownloaded($episodeDir)
                
                $statusColor = if ($isDownloaded) { "Green" } else { "White" }
                $statusSymbol = if ($isDownloaded) { "✓" } else { "○" }
                
                Write-Host ("    {0}. [{1}] {2} [{3}] {4}" -f $episodeIndex, $episode.Bvid, $episode.Title, $durationStr, $statusSymbol) -ForegroundColor $statusColor
            }
        }
        
        Write-Host "`n===================================`n" -ForegroundColor Yellow
    }
    
    # 步骤3：下载视频
    [void] Download() {
        if (-not $this.IsPrepared) {
            Write-Error "请先调用 Prepare() 准备下载"
            return
        }
        
        Write-Host "`n========== 开始下载 ==========" -ForegroundColor Magenta
        
        # 初始化目录结构
        $tmpDir = $this.InitializeDirectories()
        
        # 遍历下载列表
        $totalEpisodes = $this.PlaylistInfo.DownloadList.Count
        $currentIndex = 0
        
        foreach ($episode in $this.PlaylistInfo.DownloadList) {
            $currentIndex++
            
            Write-Host "`n---------- [$($currentIndex)/$($totalEpisodes)] 下载视频 ----------" -ForegroundColor Cyan
            Write-Host "标题: $($episode.Title)" -ForegroundColor Yellow
            Write-Host "BV号: $($episode.Bvid)" -ForegroundColor Yellow
            
            # 标记是否实际下载了视频（用于决定是否等待）
            $downloaded = $false
            
            try {
                # 下载单个视频，并获取是否实际下载的结果
                $downloaded = $this.DownloadSingleEpisode($episode, $tmpDir)
            }
            catch {
                $episode.Status = "Failed"
                Write-Error "下载视频失败: $($episode.Title)"
                Write-Error "错误信息: $($_.Exception.Message)"
                # 继续执行下一个视频
            }
            
            # 仅在实际下载（非跳过）后，等待 5 秒，避免请求过于频繁
            if ($downloaded -and $currentIndex -lt $totalEpisodes) {
                Write-Host "等待 5 秒后继续下一个视频..." -ForegroundColor Gray
                Start-Sleep -Seconds 5
            }
            
            # 测试用：在循环中放一个 break
            # if($currentIndex -gt 5) {
            #     break
            # }
        }
        
        # 所有下载完成后，创建软链接
        $this.CreateSymlinksForAllEpisodes()
        
        # 打印下载完成信息
        $this.PrintDownloadSummary()
    }
    
    # 初始化目录结构（tmp 目录）
    hidden [string] InitializeDirectories() {
        # 创建输出目录下的 tmp 目录（用于缓存）
        $tmpDir = Join-Path $this.OutputDirectory "tmp"
        if (-not (Test-Path -LiteralPath $tmpDir)) {
            New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
            Write-Host "✓ 创建临时目录: $tmpDir" -ForegroundColor Green
        }
        
        # 注意：不再创建 output 目录，软链接直接输出到 section 目录下
        
        return $tmpDir
    }
    
    # 下载单个视频
    # 返回 $true 表示实际下载了，$false 表示已下载过（跳过）
    hidden [bool] DownloadSingleEpisode([object]$episode, [string]$tmpDir) {
        # 1. 创建目标目录结构并获取目录路径
        $episodeDir = $this.CreateEpisodeDirectory($episode)
        
        # 2. 检查是否已经下载过（info.json 文件存在）
        if ($this.IsEpisodeAlreadyDownloaded($episodeDir)) {
            Write-Host "✓ 视频已下载过（info.json 存在），跳过: $($episode.Title)" -ForegroundColor Green
            return $false
        }
        
        # 3. 创建缓存目录并下载视频
        $cacheDir = $this.CreateCacheDirectory($tmpDir)
        
        try {
            # 4. 下载视频到缓存目录
            $this.DownloadVideoToCache($episode, $cacheDir)
            
            # 5. 保存视频信息为 info.json
            $this.SaveEpisodeInfo($episode, $cacheDir)
            
            # 6. 将缓存目录下的所有文件都移到目标目录
            $this.MoveFilesFromCacheToTarget($cacheDir, $episodeDir)
            
            # 7. 删除缓存目录
            $this.CleanupCacheDirectory($cacheDir)
            
            Write-Host "✓ 视频下载完成: $($episode.Title)" -ForegroundColor Green
            return $true
        }
        catch {
            # 清理缓存目录（使用 -LiteralPath 处理特殊字符）
            if (Test-Path -LiteralPath $cacheDir) {
                Remove-Item -Path $cacheDir -Recurse -Force -ErrorAction SilentlyContinue
            }
            
            throw
        }
    }
    
    # 获取 section 的输出目录（共用方法）
    hidden [string] GetSectionOutputDirectory([string]$sectionTitle) {
        $safeSectionTitle = Get-SafeFileName $sectionTitle
        $sectionDir = Join-Path $this.OutputDirectory $safeSectionTitle
        return $sectionDir
    }
    
    # 创建视频的目标目录结构
    hidden [string] CreateEpisodeDirectory([object]$episode) {
        # 输出目录/section title/index.EPISODE.title
        $safeEpisodeTitle = Get-SafeFileName $episode.Title
        # 使用统一方法格式化序号为 3 位数字
        $formattedIndex = $this.GetFormattedIndex($episode.IndexInSection)
        $episodeDirName = "$($formattedIndex).$($episode.Bvid).$($safeEpisodeTitle)"
        
        # 使用共用方法获取 section 目录
        $sectionDir = $this.GetSectionOutputDirectory($episode.SectionTitle)
        $episodeDir = Join-Path $sectionDir $episodeDirName
        
        # 创建 section 目录（使用 -LiteralPath 处理特殊字符）
        if (-not (Test-Path -LiteralPath $sectionDir)) {
            New-Item -ItemType Directory -Path $sectionDir -Force | Out-Null
            Write-Host "✓ 创建章节目录: $sectionDir" -ForegroundColor Green
        }
        
        # 创建 episode 目录（使用 -LiteralPath 处理特殊字符）
        if (-not (Test-Path -LiteralPath $episodeDir)) {
            New-Item -ItemType Directory -Path $episodeDir -Force | Out-Null
            Write-Host "✓ 创建视频目录: $episodeDir" -ForegroundColor Green
        }
        
        return $episodeDir
    }
    
    # 判断视频是否已下载完成（类方法）
    hidden [bool] TestEpisodeDownloaded([string]$DirectoryPath) {
        # 检查目录是否存在（使用 -LiteralPath 处理特殊字符如方括号）
        if (-not (Test-Path -LiteralPath $DirectoryPath)) {
            return $false
        }
        
        # 检查 info.json 文件是否存在（使用 -LiteralPath 处理特殊字符）
        $infoJsonPath = Join-Path $DirectoryPath "info.json"
        if (Test-Path -LiteralPath $infoJsonPath) {
            return $true
        }
        
        return $false
    }
    
    # 检查视频是否已经下载过（调用类方法）
    hidden [bool] IsEpisodeAlreadyDownloaded([string]$episodeDir) {
        return $this.TestEpisodeDownloaded($episodeDir)
    }
    
    # 创建缓存目录
    hidden [string] CreateCacheDirectory([string]$tmpDir) {
        $randomName = [System.Guid]::NewGuid().ToString("N")
        $cacheDir = Join-Path $tmpDir $randomName
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
        Write-Host "✓ 创建缓存目录: $cacheDir" -ForegroundColor Green
        return $cacheDir
    }
    
    # 下载视频到缓存目录
    hidden [void] DownloadVideoToCache([object]$episode, [string]$cacheDir) {
        # 验证输入参数
        if ([string]::IsNullOrEmpty($episode.Bvid)) {
            throw "episode.Bvid 为空，无法下载视频"
        }
        
        if ([string]::IsNullOrEmpty($cacheDir) -or -not (Test-Path -LiteralPath $cacheDir)) {
            throw "缓存目录不存在或无效: $cacheDir"
        }
        
        # 拼接 URL
        $url = "https://www.bilibili.com/video/$($episode.Bvid)"
        Write-Host "下载 URL: $url" -ForegroundColor Cyan
        Write-Host "缓存目录: $cacheDir" -ForegroundColor Cyan
        Write-Host "开始下载..." -ForegroundColor Yellow
        
        # 保存当前位置的路径字符串
        $originalPath = $PWD.Path
        
        try {
            # 切换到缓存目录
            Set-Location $cacheDir
            
            # 使用 BBDown 下载（添加常用参数）
            # -y: 自动确认
            # --audio-only: 仅下载音频（根据需要取消注释）
            # --video-only: 仅下载视频（根据需要取消注释）
            $bbdownArgs = @(
                $url,
                "-y"  # 自动确认所有提示
            )
            
            Write-Host "执行命令: BBDown $url -y" -ForegroundColor Gray
            
            # 执行 BBDown 并实时显示输出
            & BBDown @bbdownArgs 2>&1 | ForEach-Object {
                $line = $_
                Write-Host $line
            }
            
            # 检查 BBDown 执行结果
            if ($LASTEXITCODE -ne 0) {
                throw "BBDown 命令执行失败，错误码: $LASTEXITCODE"
            }
            
            # 验证是否下载成功（检查是否有文件生成）
            $downloadedFiles = Get-ChildItem -LiteralPath $cacheDir -File | Where-Object { $_.Name -ne "info.json" }
            if ($downloadedFiles.Count -eq 0) {
                throw "BBDown 执行成功但未生成任何文件，请检查 BV 号是否正确: $($episode.Bvid)"
            }
            
            Write-Host "✓ 下载完成，共下载 $($downloadedFiles.Count) 个文件" -ForegroundColor Green
        }
        catch {
            Write-Error "下载视频时发生错误: $_"
            throw
        }
        finally {
            # 恢复原始位置
            if ($originalPath) {
                Set-Location $originalPath
            }
        }
    }
    
    # 保存视频信息为 info.json
    hidden [void] SaveEpisodeInfo([object]$episode, [string]$cacheDir) {
        $infoJsonPath = Join-Path $cacheDir "info.json"
        $episode.EpisodeData | Out-File -FilePath $infoJsonPath -Encoding UTF8
        Write-Host "✓ 保存视频信息: $infoJsonPath" -ForegroundColor Green
    }
    
    # 将缓存目录下的所有文件都移到目标目录
    hidden [void] MoveFilesFromCacheToTarget([string]$cacheDir, [string]$episodeDir) {
        Write-Host "移动文件到目标目录..." -ForegroundColor Yellow
        $cacheFiles = Get-ChildItem -LiteralPath $cacheDir -File
        foreach ($file in $cacheFiles) {
            $targetPath = Join-Path $episodeDir $file.Name
            Move-Item -LiteralPath $file.FullName -Destination $targetPath -Force
            Write-Host "  ✓ 移动: $($file.Name)" -ForegroundColor Green
        }
    }
    
    # 清理缓存目录
    hidden [void] CleanupCacheDirectory([string]$cacheDir) {
        Remove-Item -Path $cacheDir -Recurse -Force
        Write-Host "✓ 清理缓存目录" -ForegroundColor Green
    }
    
    # 获取视频文件的完整路径（动态判断视频文件扩展名）
    hidden [string] GetVideoFilePath([string]$episodeDir) {
        # 检查目录是否存在（使用 -LiteralPath 处理特殊字符如方括号）
        if (-not (Test-Path -LiteralPath $episodeDir)) {
            throw "视频目录不存在: $episodeDir"
        }
        
        # 常见视频文件扩展名
        $videoExtensions = @(".mp4", ".mkv", ".flv", ".avi", ".mov", ".wmv", ".webm", ".ts", ".m4s")
        
        # 在目录中查找视频文件
        foreach ($ext in $videoExtensions) {
            $videoFiles = Get-ChildItem -LiteralPath $episodeDir -Filter "*$ext" -File
            if ($videoFiles.Count -gt 0) {
                # 返回第一个找到的视频文件路径
                return $videoFiles[0].FullName
            }
        }
        
        # 如果没有找到常见视频文件，尝试查找任何文件（排除 info.json）
        $allFiles = Get-ChildItem -LiteralPath $episodeDir -File | Where-Object { $_.Name -ne "info.json" }
        if ($allFiles.Count -gt 0) {
            return $allFiles[0].FullName
        }
        
        throw "未找到视频文件: $episodeDir"
    }
    
    # 为所有已下载的视频创建软链接（指向视频文件）
    hidden [void] CreateSymlinksForAllEpisodes() {
        Write-Host "`n========== 创建软链接 ==========" -ForegroundColor Magenta
        
        # 不再使用 output 子目录，软链接直接输出到 section 目录下
        
        foreach ($section in $this.PlaylistInfo.Sections) {
            # 使用共用方法获取 section 的软链接目录（即 section 目录）
            $sectionLinkDir = $this.GetSectionOutputDirectory($section.Title)
            
            # 为每个 episode 创建软链接
            foreach ($episode in $section.Episodes) {
                $safeEpisodeTitle = Get-SafeFileName $episode.Title
                # 使用统一方法格式化序号为 3 位数字 (001, 002, ...)
                $formattedIndex = $this.GetFormattedIndex($episode.IndexInSection)
                $episodeDirName = "$($formattedIndex).$($episode.Bvid).$($safeEpisodeTitle)"
                $sourceDir = Join-Path $this.GetSectionOutputDirectory($episode.SectionTitle) $episodeDirName
                
                # 使用现有方法检查是否已下载
                if (-not $this.IsEpisodeAlreadyDownloaded($sourceDir)) {
                    Write-Host "跳过未下载的视频: $($episode.Title)" -ForegroundColor Yellow
                    continue
                }
                
                # 获取视频文件路径（如果失败会抛出异常）
                $videoFilePath = $this.GetVideoFilePath($sourceDir)
                
                # 验证视频文件是否存在
                if (-not (Test-Path -LiteralPath $videoFilePath)) {
                    throw "视频文件不存在: $videoFilePath"
                }
                
                # 获取视频文件扩展名
                $videoExtension = [System.IO.Path]::GetExtension($videoFilePath)
                
                # 创建文件链接（使用新的命名格式）
                # 使用统一方法格式化序号为 3 位数字
                $formattedIndex = $this.GetFormattedIndex($episode.IndexInSection)
                $linkName = "$($formattedIndex).$($safeEpisodeTitle)$($videoExtension)"
                $linkPath = Join-Path $sectionLinkDir $linkName
                
                # 创建软链接（使用 PowerShell 原生命令）
                # 无论软链接是否存在，都重新创建
                if (Test-Path -LiteralPath $linkPath) {
                    try {
                        Remove-Item -LiteralPath $linkPath -Force
                        Write-Host "✓ 删除旧软链接: $linkPath" -ForegroundColor Yellow
                    } catch {
                        throw "删除旧软链接失败: $linkPath. 错误: $_"
                    }
                }
                
                try {
                    New-Item -ItemType SymbolicLink -Path $linkPath -Target $videoFilePath -Force | Out-Null
                    Write-Host "✓ 创建软链接: $linkPath -> $videoFilePath" -ForegroundColor Green
                } catch {
                    throw "创建软链接失败: $linkPath -> $videoFilePath. 错误: $_"
                }
            }
        }
    }
    
    # 打印下载完成信息
    hidden [void] PrintDownloadSummary() {
        Write-Host "`n========== 下载完成 ==========" -ForegroundColor Magenta
        Write-Host "✓ 所有视频处理完成" -ForegroundColor Green
        
        # 显示更新后的播放列表信息
        $this.ShowInfo()
    }
    
    # 创建软链接
    hidden [void] CreateSymlinks([string]$linkOutputDir) {
        Write-Host "创建软链接到: $linkOutputDir" -ForegroundColor Cyan
        
        # 注意：新方法已将软链接直接输出到 section 目录下
        # 此方法有参数为了保持向后兼容性，但实际软链接会创建在 section 目录下
        
        foreach ($section in $this.PlaylistInfo.Sections) {
            # 使用共用方法获取 section 的软链接目录（即 section 目录）
            $sectionLinkDir = $this.GetSectionOutputDirectory($section.Title)
            
            # 为每个 episode 创建软链接
            foreach ($episode in $section.Episodes) {
                if ($episode.Status -ne "Completed") {
                    continue
                }
                
                $safeEpisodeTitle = Get-SafeFileName $episode.Title
                # 使用统一方法格式化序号为 3 位数字
                $formattedIndex = $this.GetFormattedIndex($episode.IndexInSection)
                $episodeDirName = "$($formattedIndex).$($episode.Bvid).$($safeEpisodeTitle)"
                $sourceDir = $this.GetSectionOutputDirectory($episode.SectionTitle)
                $linkName = $episodeDirName
                $linkPath = Join-Path $sectionLinkDir $linkName
                
                # 检查源目录是否存在（使用 -LiteralPath 处理特殊字符）
                if (-not (Test-Path -LiteralPath $sourceDir)) {
                    Write-Warning "源目录不存在: $sourceDir"
                    continue
                }
                
                # 创建软链接（使用 PowerShell 原生命令，创建目录链接）
                if (-not (Test-Path -LiteralPath $linkPath)) {
                    try {
                        New-Item -ItemType SymbolicLink -Path $linkPath -Target $sourceDir -Force | Out-Null
                        Write-Host "✓ 创建软链接: $linkPath -> $sourceDir" -ForegroundColor Green
                    } catch {
                        Write-Warning "创建软链接失败: $linkPath. 错误: $_"
                    }
                } else {
                    Write-Host "软链接已存在: $linkPath" -ForegroundColor Yellow
                }
            }
        }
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

# 脚本入口点
# 直接执行主程序，不使用条件判断
# 如果用户通过 Dot Sourcing 方式加载脚本（. .\script.ps1），则不会自动执行 Main
Write-Host "========== B站播放列表下载工具 ==========" -ForegroundColor Magenta

# 设置当前目录为脚本所在目录
$scriptDir = $PSScriptRoot
if (-not $scriptDir) {
    # 如果 PSScriptRoot 为空，尝试使用 MyInvocation
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
}
if ($scriptDir) {
    Set-Location $scriptDir
    Write-Host "脚本目录: $scriptDir" -ForegroundColor Cyan
}

# 处理 JsonPath 参数
if (-not $JsonPath) {
    # 如果未提供 JsonPath，使用默认测试文件
    $JsonPath = "./data/demo.json"
    Write-Host "未提供 JsonPath 参数，使用默认测试文件: $JsonPath" -ForegroundColor Yellow
}

# 调用 Main 函数
Main -JsonPath $JsonPath -OutputDir $OutputDir
