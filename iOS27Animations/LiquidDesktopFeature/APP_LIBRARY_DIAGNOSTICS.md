# App 资源库性能诊断

0.3.55 的真机反馈仍有严重卡顿。安装清单、编译结果和限量渲染日志都不能证明哪一段拖慢了当前帧。用同一台设备、同一主题和设置、相同起始温度与重复滑动路线做对照。

## 不重装的第一组对照

保留液态桌面及其 `LiquidDesktopBackboard` 后端。A 保持当前所有设置；B 只在 Choicy 的 SpringBoard 配置中临时停用 `iOS2627Anims`，不要停用 `LiquidDesktop`，也不要改其他插件。手动重新载入桌面后比较同一段上下滑动。恢复 Choicy 设置并再次重新载入桌面即可撤销。若刚更新过后端，准备两组条件前先确认 `backboardd` 已加载同一后端，不把 Respring 当成 `backboardd` 重载。另记录用户实际使用且流畅的独立包名称和版本，避免拿不同的独立产品当作同一基线。

若只停主模块就恢复，优先查它与 SpringBoard 的交互，而不是降级玻璃。若仍卡，再以独立版作对照，检查桌面前端、合成进程和 GPU 的帧时间。卡顿实测和发热实测应分开记录；看中位数与 P95 帧间隔、长帧数、CPU/GPU 活跃时间及相同负载下的温升趋势，而不是只看平均帧率。保留实时背景、材质、分辨率与滚动行为才算通过。

## 可选 Instruments 构建

工作流 `build-both-architectures.yml` 的 `profile_app_library` 默认 `false`；只在获准的诊断构建中设为 `true`。产物归档名带 `-profile`，验包收据记录 `profileAppLibrary`；不能用它代替正式发布包。不改原始上游树、光学参数、帧策略或诊断范围外的渲染行为。

在支持附件采集的 Mac/设备上使用 Instruments：用 Animation Hitches / Core Animation 看帧停顿，用 Metal System Trace 看 GPU 和队列，用 Points of Interest 查看 `com.ning.ios2627anims.desktop` / `AppLibraryPerformance` 标记。标记区分 Pod 系统布局回调、插件刷新、Folder 后端总计、几何 IPC、系统纹理准备、编码器切换、CPU 编码和临时纹理分配。后端标记也覆盖普通文件夹，记录时只在 App 资源库滚动并截取对应时间窗。CPU 编码间隔不是 GPU 执行时间，也不直接代表帧率。标记不开新定时器、不写诊断文件、不添加 GPU 完成回调；测量本身有开销，不用带标记包对外宣称已消除掉帧。
