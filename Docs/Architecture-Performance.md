# 播放与歌词性能记录

基准 d9e3f790。执行 `node Scripts/architecture-audit.mjs d9e3f790` 统计跟踪的 Swift 文件、任务与时钟调用点以及相同资源。调用点数不能换算为运行时开销。

[基线 CI](https://github.com/QingYaoSheep/amll-player/actions/runs/48987315707) 直接包和普通 iPad 通过。iPhone 日志中 15 个失败用例，包含本地封面回退、主句与背景退亮、长音软回退、9 项快捷设置、玻璃连续性、房间胶囊及私人 FM。Node 7 项通过。

复测使用同一设备、同一首缓存歌曲和同一份歌词。分别用 60 和 120 Hz，在网易云播放时打开 Apple Music 背景，切换普通与沉浸、浏览回跳、暂停恢复并重复切歌。记录每轮 15 分钟的帧间隔 P50/P95/P99、超出帧预算 1.5 倍的帧数、CPU、GPU、内存、能源和热状态，三轮取中位数。真机数据待测。
