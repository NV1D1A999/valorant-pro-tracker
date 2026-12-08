import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../services/henrik_api.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 帮助与反馈 (我的页底部列表入口).
/// 上面是反馈提交表单 (H2, 2.0.0: 标题 + 内容 + 可选联系方式 +
/// 可选截图, 走后端 POST /api/v1/users/me/feedback, 截图另外
/// POST 到 .../screenshot), 下面「请联系下方管理员」+ 三个联系方式
/// (Discord / 微信 / QQ), 每行点一下复制并提示已复制.
///
/// 联系方式是用户本人的真实信息 (用户 2026-12-04 13:48 指定):
/// 直接写死在页面代码里, 不从后端或其他地方读.
class HelpFeedbackPage extends StatefulWidget {
  final AppState state;
  const HelpFeedbackPage({super.key, required this.state});

  @override
  State<HelpFeedbackPage> createState() => _HelpFeedbackPageState();
}

class _HelpFeedbackPageState extends State<HelpFeedbackPage> {
  static const List<({String label, String value, String mark, Color color})>
      _contacts = [
    (
      label: 'Discord',
      value: 'NV1D1A999',
      mark: 'D',
      color: Color(0xFF5865F2),
    ),
    (
      label: '微信',
      value: '343322736',
      mark: '微',
      color: Color(0xFF07C160),
    ),
    (
      label: 'QQ',
      value: '343322736',
      mark: 'Q',
      color: Color(0xFF12B7F5),
    ),
  ];

  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  Uint8List? _screenshotBytes;
  String? _screenshotMime;
  bool _submitting = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    _contactCtrl.dispose();
    super.dispose();
  }

  Future<void> _copy(BuildContext context, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(widget.state.t('vipCopied'))),
    );
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _pickScreenshot() async {
    try {
      final file =
          await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.lengthInBytes > 5 * 1024 * 1024) {
        _snack(widget.state.t('feedbackScreenshotTooBig'));
        return;
      }
      setState(() {
        _screenshotBytes = bytes;
        _screenshotMime = file.mimeType ??
            (file.name.toLowerCase().endsWith('.png')
                ? 'image/png'
                : file.name.toLowerCase().endsWith('.webp')
                    ? 'image/webp'
                    : 'image/jpeg');
      });
    } catch (_) {
      _snack(widget.state.t('feedbackScreenshotFailed'));
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    final client = widget.state.api;
    try {
      final id = await client.submitFeedback(
        title: _titleCtrl.text.trim(),
        body: _bodyCtrl.text.trim(),
        contact:
            _contactCtrl.text.trim().isEmpty ? null : _contactCtrl.text.trim(),
      );
      if (_screenshotBytes != null && id.isNotEmpty) {
        await client.uploadFeedbackScreenshot(
            id, _screenshotBytes!, _screenshotMime ?? 'image/jpeg');
      }
      if (!mounted) return;
      _titleCtrl.clear();
      _bodyCtrl.clear();
      _contactCtrl.clear();
      setState(() {
        _screenshotBytes = null;
        _screenshotMime = null;
      });
      _snack(widget.state.t('feedbackSubmitted'));
    } on HenrikException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack(widget.state.t('feedbackSubmitFailed'));
    } finally {
      client.dispose();
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('helpFeedback'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VCard(
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _titleCtrl,
                      maxLength: 100,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        labelText: st.t('feedbackTitle'),
                        hintText: st.t('feedbackTitleHint'),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? st.t('feedbackTitleRequired')
                          : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _bodyCtrl,
                      maxLength: 2000,
                      maxLines: 5,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        labelText: st.t('feedbackBody'),
                        hintText: st.t('feedbackBodyHint'),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? st.t('feedbackBodyRequired')
                          : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _contactCtrl,
                      maxLength: 128,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        labelText: st.t('feedbackContact'),
                        hintText: st.t('feedbackContactHint'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_screenshotBytes != null)
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(AppTheme.tileRadius),
                            child: Image.memory(_screenshotBytes!,
                                height: 160, fit: BoxFit.cover),
                          ),
                          Positioned(
                            right: 4,
                            top: 4,
                            child: InkWell(
                              onTap: () => setState(() {
                                _screenshotBytes = null;
                                _screenshotMime = null;
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(st.t('feedbackScreenshotRemove'),
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: Colors.white)),
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _pickScreenshot,
                        icon: const Icon(Icons.image, size: 18),
                        label: Text(st.t('feedbackScreenshotAdd'),
                            style: const TextStyle(
                                fontWeight: FontWeight.w500)),
                      ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _submitting ? null : _submit,
                      child: Text(
                          _submitting
                              ? st.t('feedbackSubmitting')
                              : st.t('feedbackSubmit'),
                          style:
                              const TextStyle(fontWeight: FontWeight.w500)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            VCard(
              child: Text(
                st.t('helpIntro'),
                style: const TextStyle(
                    fontSize: 14, height: 1.6, fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              st.t('contactAdmin'),
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 8),
            VCard(
              child: Column(
                children: [
                  for (var i = 0; i < _contacts.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _contactRow(context, _contacts[i]),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _contactRow(
      BuildContext context,
      ({String label, String value, String mark, Color color}) c) {
    return InkWell(
      onTap: () => _copy(context, c.value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: c.color,
                borderRadius: BorderRadius.circular(AppTheme.tileRadius),
              ),
              alignment: Alignment.center,
              child: Text(
                c.mark,
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: Colors.white),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.label,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text(c.value,
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary)),
                ],
              ),
            ),
            const Icon(Icons.copy,
                size: 18, color: AppTheme.textMuted),
          ],
        ),
      ),
    );
  }
}
