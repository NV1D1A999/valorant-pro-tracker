import 'package:flutter/material.dart';
import '../services/henrik_api.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// 绑定 / 解绑弹窗 (我的页 + 隐私设置页共用).
/// 按 BINDING_API_CONTRACT.md (后端 1.3.0) 接:
/// POST /api/v1/me/binding { riotName, riotTag, affinity, password },
/// DELETE /api/v1/me/binding { password }.
/// password 是软件账号密码 (重新认证用), 绝不是游戏密码; 请求体里
/// 绝不出现 gamePassword / riotPassword 字段.
/// 失败按后端 error 码显示明确原因, 不只显示「失败」.

/// 后端 error 码 -> 界面文案 (契约错误码表).
String bindingErrorMessage(AppState st, GameBindingException e,
    {required String fallbackKey}) {
  switch (e.code) {
    case 'UNAUTHORIZED':
      return st.t('errPasswordWrong');
    case 'PLAYER_NOT_FOUND':
      return st.t('errPlayerNotFound');
    case 'REGION_MISMATCH':
      return st.t('errRegionMismatch');
    case 'PUUID_ALREADY_BOUND':
      return st.t('errAlreadyBound');
    case 'RATE_LIMITED':
    case 'HENRIK_RATE_LIMITED':
      if (e.retryAfterSeconds != null) {
        return '${st.t('errRateLimitedBinding')}'
            ' (${st.t('retryAfterSeconds', params: {'s': '${e.retryAfterSeconds}'})})';
      }
      return st.t('errRateLimitedBinding');
    case 'VALIDATION_ERROR':
      // 含游戏密码字段也被后端以 VALIDATION_ERROR 拒绝: 明确告诉用户
      // 本平台不接受游戏密码 (契约要求).
      return st.t('bindFailed');
    default:
      return st.t(fallbackKey);
  }
}

/// 绑定游戏账号弹窗. 成功返回 true (调用方刷新绑定卡片与游戏资料).
Future<bool> showBindGameAccountDialog(
    BuildContext context, AppState state) async {
  final nameController = TextEditingController();
  final tagController = TextEditingController();
  final passwordController = TextEditingController();
  var affinity = state.region;
  var busy = false;
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> submit() async {
            final name = nameController.text.trim();
            final tag = tagController.text.trim();
            final password = passwordController.text;
            if (name.isEmpty || tag.isEmpty || password.isEmpty) {
              setDialogState(() => error = state.t('bindFailed'));
              return;
            }
            setDialogState(() {
              busy = true;
              error = null;
            });
            try {
              final client = state.api;
              try {
                await client.bindGameAccount(
                  riotName: name,
                  riotTag: tag,
                  affinity: affinity,
                  password: password,
                );
              } finally {
                client.dispose();
              }
              if (context.mounted) Navigator.of(context).pop(true);
            } on GameBindingException catch (e) {
              if (context.mounted) {
                setDialogState(() {
                  busy = false;
                  error = bindingErrorMessage(state, e,
                      fallbackKey: 'bindFailed');
                });
              }
            } catch (_) {
              if (context.mounted) {
                setDialogState(() {
                  busy = false;
                  error = state.t('bindFailed');
                });
              }
            }
          }

          return AlertDialog(
            title: Text(state.t('bindGameAccount'),
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w500)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: InputDecoration(
                      labelText: state.t('bindRiotName'),
                      hintText: state.t('bindNameHint'),
                    ),
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: tagController,
                    decoration: InputDecoration(
                      labelText: state.t('bindRiotTag'),
                      hintText: state.t('bindTagHint'),
                    ),
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: affinity,
                    decoration: InputDecoration(
                      labelText: state.t('region'),
                    ),
                    items: AppState.regions
                        .map((r) => DropdownMenuItem(
                              value: r,
                              child: Text(r.toUpperCase(),
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500)),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDialogState(() => affinity = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: state.t('bindPassword'),
                      hintText: state.t('bindPasswordHint'),
                    ),
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (!busy) submit();
                    },
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      error!,
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.lossRed),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed:
                    busy ? null : () => Navigator.of(context).pop(false),
                child: Text(state.t('cancel')),
              ),
              ElevatedButton(
                onPressed: busy ? null : submit,
                child: Text(busy ? state.t('loading') : state.t('bindSubmit')),
              ),
            ],
          );
        },
      );
    },
  );
  nameController.dispose();
  tagController.dispose();
  passwordController.dispose();
  return ok ?? false;
}

/// 解绑游戏账号弹窗 (需输入软件密码重新认证). 成功返回 true.
Future<bool> showUnbindGameAccountDialog(
    BuildContext context, AppState state, GameBinding binding) async {
  final passwordController = TextEditingController();
  var busy = false;
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> submit() async {
            final password = passwordController.text;
            if (password.isEmpty) {
              setDialogState(() => error = state.t('errPasswordWrong'));
              return;
            }
            setDialogState(() {
              busy = true;
              error = null;
            });
            try {
              final client = state.api;
              try {
                await client.unbindGameAccount(password: password);
              } finally {
                client.dispose();
              }
              if (context.mounted) Navigator.of(context).pop(true);
            } on GameBindingException catch (e) {
              if (context.mounted) {
                setDialogState(() {
                  busy = false;
                  error = bindingErrorMessage(state, e,
                      fallbackKey: 'unbindFailed');
                });
              }
            } catch (_) {
              if (context.mounted) {
                setDialogState(() {
                  busy = false;
                  error = state.t('unbindFailed');
                });
              }
            }
          }

          return AlertDialog(
            title: Text(state.t('unbindAccount'),
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w500)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${binding.riotId} · ${binding.affinity.toUpperCase()}',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    state.t('unbindConfirm'),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: state.t('bindPassword'),
                      hintText: state.t('bindPasswordHint'),
                    ),
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (!busy) submit();
                    },
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      error!,
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.lossRed),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed:
                    busy ? null : () => Navigator.of(context).pop(false),
                child: Text(state.t('cancel')),
              ),
              ElevatedButton(
                onPressed: busy ? null : submit,
                child: Text(busy ? state.t('loading') : state.t('confirm')),
              ),
            ],
          );
        },
      );
    },
  );
  passwordController.dispose();
  return ok ?? false;
}
