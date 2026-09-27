# OCCT 几何内核

openSolid 使用 OCCT 7.9.3 生成拉伸、旋转和切除实体的精确 B-Rep，并将派生三角网格交给 Metal 视口。C ABI 位于 `include/opensolid_geometry.h`；Swift 通过 `GeometryService` 动态加载桥接 dylib，应用层不包含 OCCT C++ 类型。

## 构建

需要 Apple Silicon、完整 Xcode、CMake 3.20+ 和系统自带的 `curl`、`tar`、`shasum`。首次构建 OCCT 可能需要数分钟和数 GB 临时空间。

在项目根目录一键构建应用并生成 DMG：

```sh
./build-dmg.sh
```

默认输出到 `dist/openSolid-<版本>-macos-arm64.dmg`。可通过 `--output /path/to/file.dmg` 指定输出路径，或通过 `--configuration Debug` 生成 Debug 包。脚本会检查 Metal Toolchain 并实际编译视口 shader，构建 OCCT、运行几何桥接测试、打包运行库和许可证，并在 DMG 中放入应用及 `/Applications` 快捷方式。DMG 使用 ad-hoc 签名，仅用于本地测试；正式分发还需 Developer ID 签名与公证。

构建缓存默认位于项目旁边的 `.openSolid-cache`。当前项目放在 `/Volumes/Software2` 外置盘，因此 OCCT 源码、CMake 构建树、安装库、Xcode DerivedData、Metal 检查产物和下载的 Metal Toolchain 组件都放在该外置盘。可设置 `OPEN_SOLID_CACHE_DIR` 更改总缓存位置；也可用 `OPEN_SOLID_DERIVED_DATA_DIR` 或 `OPEN_SOLID_GEOMETRY_BUILD_DIR` 单独覆盖对应目录。首次构建会通过 Xcode 官方 `xcodebuild -downloadComponent` / `-importComponent` 流程安装缺失的 Metal Toolchain；若系统已挂载组件但 Xcode 未注册，脚本会把它缓存到外置盘，并在用户级 Toolchains 目录创建链接供 Xcode 发现。检测到独立 Metal Toolchain 后，脚本会将其标识传给 `xcodebuild -toolchain`，确保 Metal 资源阶段与预编译检查使用同一工具链。

单独构建几何内核：

```sh
brew install cmake
./openSolid/Geometry/build-kernel.sh "/path/to/openSolid.app"
```

脚本下载固定的 `V7_9_3` 源码归档并校验 SHA-256，在项目旁边 `.openSolid-cache/OCCT/7.9.3` 下构建共享运行库和 C++ 几何测试；通过测试后，把桥接库、OCCT 动态库和许可文件复制进应用包。可通过 `OPEN_SOLID_CACHE_DIR` 或 `OPEN_SOLID_GEOMETRY_BUILD_DIR` 指定可复用的构建目录。
默认使用 4 个并行构建任务；可通过 `OPEN_SOLID_BUILD_JOBS` 调整。

在 Xcode 中再次构建应用后运行。未打包桥接库时，应用会在状态栏报告内核不可用，不会退回到近似几何。

## 范围

当前每个文档支持一个草图和一个基体特征；矩形、圆形和 3–12 边多边形可用于拉伸凸台或旋转凸台。拉伸凸台可以带一个拉伸切除、旋转切除，或沿全局轴平移的线性阵列；孔向导提供圆形草图到拉伸切除的简化流程。一个文档只允许一个后续修改特征。JSON 文档保存草图与特征参数；OCCT B-Rep 和 Metal 网格均在打开或预览时重建，不写入文档。尚未支持多草图／多特征历史重建、螺纹规格、约束求解、圆角或倒角。

OCCT 按其随源码发布的 LGPL 2.1 和特别例外条款使用；构建脚本会将许可与例外文本复制到应用包 `Contents/Resources/ThirdPartyLicenses/OCCT`。运行时动态链接本项目启用的 OCCT 工具包（包括布尔运算所需的 TKBO），工具包列表见 `CMakeLists.txt` 和构建脚本。正式分发前仍需确定 openSolid 自身许可并复核完整第三方许可义务。
