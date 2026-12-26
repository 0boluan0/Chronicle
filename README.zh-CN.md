<p align="center">
  <img src="Chronicle/Assets.xcassets/Journal.appiconset/Journal-128.png" width="72" height="72" alt="">
</p>
<h1 align="center">Chronicle</h1>
<p align="center"><strong>今天学了多久？这周的时间花在哪些课程和项目上？</strong></p>
<p align="center">留在 Mac 菜单栏，自动记录。无需账号、手动计时或每日复盘。</p>
<p align="center">
  <a href="https://github.com/0boluan0/Chronicle/releases/latest"><strong>下载 Mac 版</strong></a>
  &nbsp; · &nbsp; <a href="README.md">English</a>
  &nbsp; · &nbsp; <a href="docs/time-estimates.md">估算原理</a>
  &nbsp; · &nbsp; <a href="docs/privacy-and-permissions.md">隐私与权限</a>
</p>

> **安装 1.2.0 前请留意** · 已用 Developer ID 签名，尚未完成 Apple 公证。实测 Gatekeeper 会拦截应用。打开前请核对[发布页的校验值](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.0)，并阅读 [Apple 安全说明](https://support.apple.com/zh-cn/102445)。

<p align="center">
  <img src="docs/images/overview-zh-Hans.png" width="804" alt="时间概览，学习与练习 3 小时 40 分，项目工作 2 小时 10 分。下方展示每小时的分布以及课程和项目明细">
</p>
<p align="center"><sub>真实界面，使用模拟数据。图中 3 小时 40 分的学习时间已包含 30 分钟练习。</sub></p>

## 设置一次，一个月后再来看

1. 从 [GitHub Releases](https://github.com/0boluan0/Chronicle/releases/latest) 下载 DMG 和同名校验文件，先查看该版本的签名与公证状态。打开磁盘映像，把 Chronicle 拖到「应用程序」。
2. 完成首次设置，勾选「登录后自动启动 Chronicle」。关掉主窗口后仍会记录，退出应用就会停止。
3. 如果常用浏览器或阅读器学习，在「设置 → 隐私」里仅添加你信任的应用，打开标题采集，选择「完整标题」，按提示允许辅助功能。这样才能从标题区分课程、项目和普通网页。标题可能含有私人信息。
4. 点菜单栏看今天的学习时间。在 Chronicle 里按 ⌘0 打开概览，按天、周、月或年查看。点数字、柱形或课程名可核对原始时段。

支持 macOS 14 及以上，兼容 Apple 芯片和 Intel。把两个下载文件放在同一目录，在该目录运行 `shasum -a 256 -c Chronicle-v1.2.1.dmg.sha256` 校验，版本号请换成实际下载的版本。

## 三个数字分别怎么算

| 指标 | 包含的时间 |
| --- | --- |
| 学习与练习 | 课程、研究、练习。邮件里提到了课程，仍归到浅度工作。 |
| 深度工作 | 课程、研究、项目。这个分类描述活动类型，无法判断当时有多专心。 |
| 学习与项目总投入 | 课程、研究、练习、项目。每秒只计一次。 |

这三个指标有重叠，不能相加。空闲、休闲和未分类的时间单列。记录中断的时段保留空白。

**离开座位时**，默认前 5 分钟仍可能算给当前应用。媒体播放或「保持活跃」规则可能延长这段时间。锁屏或暂停记录可以立即结束计时。如果短暂空闲后又回到同一份学习资料，Chronicle 可能把这段空闲计为阅读。可在「估算方式」里关闭推断。

- **想看具体课程**　课号、学科和项目会分别汇总。分类有误时可以改一次，也可以让 Chronicle 记住这个应用中完全相同的标题。
- **想写周报**　切到「周」，打开周报素材。按天列出学习、项目和事务时间。默认略去休闲、空闲与未分类时间，也可以打开开关查看完整统计。两种版本都省略原始窗口标题和私人笔记，不会把停留时间写成已经完成的成果。
- **想补充线下工作**　可以在日记里手动录入，整理工作块并确认复盘。补录内容和电脑记录的自动估算分开保存。

## 数据留在本机

Chronicle 不截屏、不记录按键内容、不索引文件，也不会上传活动历史。默认只记录应用和时间。保存标题时，默认的隐私指纹无法直接读出新课程名。应用标签和规则也可以用来归类。

本地数据库位于 `~/Library/Application Support/Chronicle`，由 SQLCipher 加密，密钥保存在本机钥匙串里。换 Mac 前，请在「隐私」中导出并验证带口令的便携归档，单独保管口令。导出的文本和 CSV 是普通文件，请自行选择保存位置。

[备份与恢复](docs/data-safety.md) · [开发与贡献](CONTRIBUTING.md) · [MIT 许可证](LICENSE) · [第三方声明](Chronicle/Resources/ThirdPartyNotices.md)
