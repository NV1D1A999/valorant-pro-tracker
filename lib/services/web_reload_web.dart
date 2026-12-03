// Web: 刷新当前页面 (由用户主动点击, 不打断正在填写的表单).
// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

void reloadPage() => html.window.location.reload();
