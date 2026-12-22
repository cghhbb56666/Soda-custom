# Soda 安卓版与 Windows 版

Soda 的安卓与 Windows 版，一套 Flutter 代码，界面与 iOS 版共用同一套设计令牌（强调色、圆角、间距、字阶）：环境色背景、深层玻璃表面、悬浮胶囊底栏与迷你播放器。

## 功能

- 漫游：问候、继续播放、最近播放、我喜欢
- 搜索：三条线路并行搜歌，搜索历史、热门搜索
- 播放：全屏播放页、音质切换（母带 / Hi-Res / 无损 / 高音质 / 标准）、随机、循环、播放列表、下载到本地
- 歌词：同步歌词、点行跳转、翻译开关
- 资料库：我喜欢、最近播放、自建歌单、导入歌单链接
- 设置：音质、深色模式、环境色、歌词翻译

## 构建

```bash
flutter pub get
flutter build apk --release        # 安卓
flutter build windows --release    # Windows
```

CI 在 GitHub Actions 上自动打包 APK 与 Windows zip。

## 界面 3.0

- 设计层在 `lib/ui30.dart`：令牌、动效（尊重系统减少动态）、深层玻璃表面、按压/悬停/键盘焦点反馈、均衡器与进度线、分段控件。
- 宽窗口（≥1024）用侧边导航替代底栏，队列可作侧栏打开；设置分组与快捷入口在宽屏双栏展开。键盘：Ctrl+K 搜索、Ctrl+1–4 切页、媒体键播放控制、播放页 Esc 关闭。
- 安卓返回键先关队列/回搜索页；播放页顶栏下滑关闭。
- 测试：`flutter test`；界面截图在 `test/goldens/`，用 `flutter test --update-goldens test/ui30_golden_test.dart` 重新生成（需要本机 CJK 字体，缺失时自动跳过）。

发行人 HAo Studio · 官网 https://lauranthao.github.io/Soda/
