# PXB Slide Reader

made by DrGe

<img src="macos/Assets/AppIcon.png" alt="PXB Reader" width="86">

适用于 SQLite/JPEG 型 PXB 病理扫描切片的离线阅片与转换工具。提供原生 macOS 应用和独立的 Python 命令行工具。两者都可以将所选焦平面的整张切片导出为金字塔 TIFF，直接复制原始 JPEG 瓦片，保留像素尺寸、原有细节和数据库提供的像素间距。

## Mac 阅片与转换

解压完整包 `PXB-Reader-source.zip` 后，在 `pxb-slide-reader` 文件夹中双击 **PXB Reader.app** 即可运行。旁边的 `macos/` 和 `src/` 分别存放 Swift 与 Python 源码。

[中文使用说明](使用说明.txt)也可在应用的「帮助 → PXB Reader 使用说明」中打开。

解压 `PXB-Reader-macOS.zip`，双击 **PXB Reader.app**，点 **打开切片…** 选择本地 `.pxb`。也可以在 Finder 中使用“打开方式”。构建目标为 macOS 12 及以上，包含 Apple Silicon 和 Intel 两种架构。应用使用系统自带的 AppKit、ImageIO 和 SQLite，无需配置 Python。随附构建使用本地签名，未做 Apple 公证。如果 macOS 拦截下载的应用，可使用下面的命令从源码构建。

| 操作 | 作用 |
| --- | --- |
| 滚轮、触控板捏合或双击 | 以指针位置为中心缩放 |
| 拖动 | 平移当前视野 |
| 适合窗口 / ⌘0 | 查看全片 |
| 原始像素 / ⌘1 | 一个切片像素对应一个屏幕物理像素，适配 Retina |
| Z 选择框 | 有多个焦平面时切换 |
| 导出 → 整张切片 · 原分辨率 TIFF | 写入所选焦平面的全部有效金字塔层级，采用 BigTIFF 格式；支持取消 |
| 导出 → 当前视野 · PNG / JPEG | 以当前屏幕视野和缩放比例导出，不含工具栏。PNG 适合保留视野像素，JPEG 会重新压缩 |

整片 TIFF 可用 OpenSlide 打开。Mac 应用默认保存到你选定的目录，导出完成后在 Finder 中定位文件。CLI 还支持按精确坐标提取原分辨率 PNG。

在安装 Xcode Command Line Tools 的 Mac 上构建通用应用和 ZIP：

```bash
bash macos/build.sh
open "dist/PXB Reader.app"
```

## 拖放与批量转换

从 Finder 将一张 PXB 拖入阅片区即可打开；拖入多个文件或整个文件夹会打开转换队列。也可以从工具栏 **批量转换…** 或 **文件 → 批量转换…**（⌘B）进入。

1. 点 **添加文件…** 多选切片，或点 **添加文件夹…** 递归查找 PXB。在批量窗口内拖入文件或文件夹也会加入队列，同一路径自动去重。
2. 选择输出文件夹，点 **开始转换**。每张切片的所有有效分辨率层都写入金字塔 TIFF。多焦平面切片按 Z 分别导出（例如 `sample_z0.tiff`）。
3. 在队列查看结果。重名会追加编号，单张失败后继续处理后续文件。取消后可以再次点开始，跳过本队列已完成的项目。双击完成行可在 Finder 定位结果。

## Python 命令行

在仓库根目录运行（Python 3.10 或以上）：

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install .
python examples/make_demo.py demo.pxb
pxb-reader demo.pxb info
pxb-reader demo.pxb preview overview.jpg --max-side 1600
pxb-reader demo.pxb region region.png 24 18 40 32
pxb-reader demo.pxb export-tiff slide.tiff
```

将 `demo.pxb` 替换为实际切片路径。带空格的路径需加引号。CLI 对已有输出文件报错，请指定新文件名。命令行默认选择 Z=0，可通过 `--z` 指定焦平面。用 `info` 查看可选 Scale，`region --scale` 可指定层级；默认取所选 Z 的最高分辨率。坐标原点为左上角，四个整数依次为所选层级的 X、Y、宽、高，单位为像素。PNG 按原解码像素保存，JPEG 视野图会重新编码。CLI 整片导出会根据预估容量选择经典 TIFF 或 BigTIFF。

如果希望直接运行源码，在上面已装好依赖的环境中执行：

```bash
python src/pxb_reader.py demo.pxb info
python src/pxb_reader.py demo.pxb export-tiff full-resolution.tiff
```

Python 中直接读取一个跨瓦片区域：

```python
from pxb_reader import open_slide, read_metadata, read_region

with open_slide("demo.pxb") as db:
    metadata = read_metadata(db)
    highest = next(level for level in metadata["levels"] if level["z"] == 0)
    patch = read_region(db, highest, (24, 18, 40, 32))
    patch.save("patch.png")
```

## 文件结构与兼容范围

已在一张真实 PXB 和程序生成的多焦平面样例上验证。真实病例文件及图像均不随项目分发。其他厂商或其他版本的同名扩展名需要单独核对。

| 字段 | 用途 |
| --- | --- |
| st_baseinfo.BigImageWidth / BigImageHeight | 最高分辨率整片的有效宽高 |
| st_baseinfo.MPP | 最高分辨率层的微米/像素；有效时写入 TIFF 分辨率标签 |
| ST_TITLE.xPos / yPos | 从零开始的瓦片列、行 |
| ST_TITLE.zPos / Scale | 焦平面和分辨率层级；同一切片以最高 Scale 为基准计算下采样倍数 |
| ST_TITLE.Title | 独立可解码的 JPEG 图块 |

当前实现适用于规则网格、同层等尺寸、无重叠的彩色 JPEG 瓦片。整片导出按有效尺寸裁去图像范围以外的填充瓦片，逐层保留图块原始 JPEG 字节。图像 TIFF 不包含病例表、条码和标注。原始容器仍应保留。工具用于科研图像读取与格式转换。

## 测试与发布

```bash
python -m unittest discover -s tests -v
```

测试会临时生成几何色块，核对跨块区域的像素、多焦平面、边界和 TIFF 中每一块 JPEG 的字节，并检查重复/缺失瓦片、已有输出的处理。GitHub Actions 配置了 Python 测试。Mac 原生引擎还可运行下述检验，需已安装本项目的 Python 环境和 Xcode Command Line Tools：

```bash
bash macos/test.sh
```

发布时将此目录中的源码、测试和文档推送到 GitHub。将 `dist/PXB-Reader-macOS.zip` 作为 Release 附件上传，用户即可下载运行。仓库暂未指定许可证。

## English

An offline macOS viewer and Python reader for the tested SQLite/JPEG variant of PXB whole-slide images. Pan and zoom in the native viewer, export the current view as PNG/JPEG, or copy the complete JPEG tile pyramid into a TIFF without re-encoding. Run `bash macos/build.sh` for the universal macOS app, or install the CLI with `python -m pip install .`. Generate a synthetic example with `python examples/make_demo.py demo.pxb`. No clinical slide data is included.
