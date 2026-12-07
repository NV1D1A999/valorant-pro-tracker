import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// 启动页 (v2.1.4): 冷启动先播 assets/splash/splash.mp4 一次, 播完淡入主页.
/// 素材为 1080x2412 (20:9), 与手机屏幕同比例, 全屏显示无拉伸、无裁剪.
///
/// - 点按跳过; 视频播完自动进主页; 上限为视频时长, 不循环.
/// - 视频加载失败 (含测试环境无平台实现) 时显示静态
///   assets/splash/splash.png, 停留 [fallbackDelay] 后进主页,
///   绝不黑屏、绝不报错屏.
/// - 不改启动流程、登录、导航与任何功能, 只在主页前加这一页.
class SplashScreen extends StatefulWidget {
  /// 播完后要显示的主页 (HomeShell).
  final Widget child;

  /// 视频失败时静态图停留时长.
  final Duration fallbackDelay;

  /// 兜底上限: 无论视频状态如何, 最多停留这么久就进主页.
  final Duration maxDelay;

  const SplashScreen({
    super.key,
    required this.child,
    this.fallbackDelay = const Duration(seconds: 2),
    this.maxDelay = const Duration(seconds: 8),
  });

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  static const _videoAsset = 'assets/splash/splash.mp4';
  static const _imageAsset = 'assets/splash/splash.png';

  VideoPlayerController? _controller;
  bool _videoReady = false;
  bool _navigated = false;
  Timer? _capTimer;
  Timer? _fallbackTimer;

  @override
  void initState() {
    super.initState();
    // 兜底: 视频再长也不会卡住启动.
    _capTimer = Timer(widget.maxDelay, _goHome);
    _initVideo();
  }

  Future<void> _initVideo() async {
    final controller = VideoPlayerController.asset(_videoAsset);
    _controller = controller;
    try {
      await controller.initialize();
      if (!mounted) return;
      controller.addListener(_onVideoTick);
      setState(() => _videoReady = true);
      await controller.play();
    } catch (_) {
      // 加载失败 (含测试环境): 静态图兜底, 不抛错; 静态图已在显示,
      // 停留 fallbackDelay 后进主页.
      if (!mounted) return;
      _fallbackTimer = Timer(widget.fallbackDelay, _goHome);
    }
  }

  void _onVideoTick() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final d = c.value.duration;
    if (d == Duration.zero) return;
    // 播完 (位置到达时长且已停) 即进主页.
    if (!c.value.isPlaying && c.value.position >= d) _goHome();
  }

  void _goHome() {
    if (_navigated || !mounted) return;
    _navigated = true;
    _capTimer?.cancel();
    _fallbackTimer?.cancel();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, __, ___) => widget.child,
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  void dispose() {
    _capTimer?.cancel();
    _fallbackTimer?.cancel();
    _controller?.removeListener(_onVideoTick);
    unawaited(_controller?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _goHome, // 点按跳过.
      child: Container(
        color: Colors.black,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    // 视频就绪: 全屏播放 (cover 裁剪, 与静态图同构图).
    if (_videoReady && _controller != null) {
      return SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: _controller!.value.size.width,
            height: _controller!.value.size.height,
            child: VideoPlayer(_controller!),
          ),
        ),
      );
    }
    // 初始化中或加载失败: 静态图 (绝不黑屏).
    return const SizedBox.expand(
      child: Image(
        image: AssetImage(_imageAsset),
        fit: BoxFit.cover,
      ),
    );
  }
}
