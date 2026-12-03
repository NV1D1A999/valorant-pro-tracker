// 条件导出: io 平台 (Android) 用真实下载器, 其余平台用桩.
export 'update_downloader_stub.dart'
    if (dart.library.io) 'update_downloader_io.dart';
