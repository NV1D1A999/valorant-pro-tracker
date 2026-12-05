// 2.0.8 战术模块本地化测试: key 覆盖 + 模型本地化方法 + 源码无写死中文.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/models/tactics.dart';
import 'package:valorant_pro_tracker/state/tactics_editor_state.dart';

const _tacticsKeys = <String>[
  'tacticsNetworkRetry',
  'tacticsOpenFailed',
  'tacticsOpenFailedNetwork',
  'tacticsMapUnavailableRetry',
  'tacticsSelectMap',
  'tacticsSelectSide',
  'tacticsSideColorNote',
  'tacticsAttack',
  'tacticsDefense',
  'tacticsRename',
  'tacticsRenamed',
  'tacticsRenameConflict',
  'tacticsRenameFailed',
  'tacticsRenameFailedNetwork',
  'tacticsDuplicate',
  'tacticsDuplicateNote',
  'tacticsDuplicateAction',
  'tacticsDuplicated',
  'tacticsLimitUsedUp',
  'tacticsDuplicateFailed',
  'tacticsDuplicateFailedNetwork',
  'tacticsDeletePlan',
  'tacticsDeleteConfirm',
  'tacticsDeleted',
  'tacticsDeleteFailed',
  'tacticsDeleteFailedNetwork',
  'tacticsShareText',
  'tacticsShareFailed',
  'tacticsShareFailedNetwork',
  'tacticsOpFailed',
  'tacticsOpFailedNetwork',
  'tacticsNewFolder',
  'tacticsCreateFailed',
  'tacticsCreateFailedNetwork',
  'tacticsLoginFirst',
  'tacticsLoginFirstDesc',
  'tacticsSearchHint',
  'tacticsFilterAll',
  'tacticsFilterFavorite',
  'tacticsFilterShared',
  'tacticsEmpty',
  'tacticsEmptyDesc',
  'tacticsNewPlan',
  'tacticsSharedWithMe',
  'tacticsSteps',
  'tacticsFavToggle',
  'tacticsShareLink',
  'tacticsUnnamed',
  'tacticsSaved',
  'tacticsSaveFailed',
  'tacticsSaveFailedNetwork',
  'tacticsLimitTitle',
  'tacticsLimitDesc',
  'tacticsGotIt',
  'tacticsConflictTitle',
  'tacticsConflictDesc',
  'tacticsExportFailedCanvas',
  'tacticsExportFailedEncode',
  'tacticsExportFailed',
  'tacticsSaveFirstShare',
  'tacticsTextMark',
  'tacticsTextHint',
  'tacticsPlanName',
  'tacticsPlanNameHint',
  'tacticsRenamePlanFailed',
  'tacticsAlly',
  'tacticsEnemy',
  'tacticsPlayerNameHint',
  'tacticsCarrySpike',
  'tacticsChangeAgent',
  'tacticsAgentChanged',
  'tacticsSkillsOf',
  'tacticsSkillsHint',
  'tacticsAbilityPicked',
  'tacticsExportPng',
  'tacticsSaving',
  'tacticsUnsaved',
  'tacticsMapUnavailable',
  'tacticsAddStep',
  'tacticsStepLabel',
  'tacticsStepNotesHint',
  'tacticsToolSelect',
  'tacticsToolPen',
  'tacticsToolArrow',
  'tacticsToolCircle',
  'tacticsToolRect',
  'tacticsToolText',
  'tacticsUndo',
  'tacticsRedo',
  'tacticsDeleteSelected',
  'tacticsClearStep',
  'tacticsPlace',
  'tacticsTeamCount',
  'tacticsAgentsUnavailable',
  'tacticsAgentPicked',
  'tacticsPause',
  'tacticsPlay',
  'tacticsReplay',
  'tacticsClearStepConfirm',
  'tacticsClear',
  'tacticsErrTooManyPlayers',
  'tacticsErrTooManySpikes',
  'tacticsErrDuplicatePlayerId',
  'tacticsErrPlayerMissingAgent',
  'tacticsErrPlayerOutOfBounds',
  'tacticsErrRouteTooShort',
  'tacticsErrRouteUnknownPlayer',
  'tacticsErrRoutePointOutOfBounds',
  'tacticsErrAbilityAgentNotPlaced',
  'tacticsErrAbilitySlotInvalid',
  'tacticsErrAbilityOutOfBounds',
  'tacticsErrTextEmpty',
  'tacticsErrPlayerNotFound',
  'tacticsErrUnknown',
  'tacticsRemaining',
  'tacticsRemainingUnlimited',
  'tacticsCatA',
  'tacticsCatB',
  'tacticsCatFake',
  'tacticsCatClutch',
  'tacticsCatCustom',
  'tacticsFirstStep',
  'tacticsStepName',
  'tacticsSpike',
];

void main() {
  test('战术 key 在四种语言表里齐全, 其它语言回退英文', () {
    for (final key in _tacticsKeys) {
      for (final locale in ['zh-Hans', 'zh-Hant-HK', 'zh-TW', 'en']) {
        final v = tr(locale, key);
        expect(v, isNot(key), reason: '$locale 缺少 $key');
        expect(v.isNotEmpty, isTrue, reason: '$locale 的 $key 为空');
      }
      for (final locale in ['ja', 'ko', 'es', 'pt', 'fr', 'de', 'ru']) {
        expect(tr(locale, key), tr('en', key), reason: '$locale 的 $key 应回退英文');
      }
    }
  });

  test('参数化文案替换正确', () {
    expect(tr('zh-Hans', 'tacticsRemaining', params: {'n': '3'}), '今日还可创建 3 次');
    expect(tr('en', 'tacticsRemaining', params: {'n': '3'}), '3 creations left today');
    expect(
      tr('en', 'tacticsStepLabel', params: {'n': '2', 'name': 'Opening setup'}),
      'Step 2 Opening setup',
    );
    expect(
      tr('zh-Hans', 'tacticsDeleteConfirm', params: {'name': 'A 点快攻'}),
      '确定删除「A 点快攻」吗?',
    );
    expect(
      tr('en', 'tacticsShareText', params: {'name': 'Push', 'url': 'https://x'}),
      'Tactics plan: Push\nhttps://x\n(Sign in to view)',
    );
  });

  test('校验返回错误码, 错误码都有本地化映射', () {
    const data = TacticsPageData(
      players: [],
      abilities: [TacticsAbility(id: 'a1', agentUuid: 'ghost', abilitySlot: 0, x: 0.5, y: 0.5)],
    );
    final code = data.validate();
    expect(code, 'abilityAgentNotPlaced');
    expect(tr('zh-Hans', tacticsErrorKey(code!)), '技能标记的特工未在本步放置');
    expect(tr('en', tacticsErrorKey(code)), 'That agent is not placed in this step');
    expect(tacticsErrorKey('no-such-code'), 'tacticsErrUnknown');
    for (final c in tacticsValidationErrorKeys.keys) {
      expect(tr('en', tacticsErrorKey(c)), isNot(tacticsErrorKey(c)));
    }
  });

  test('模型本地化方法按 locale 返回', () {
    const limits = TacticsLimits(plan: 'free', limit: 5, used: 2, remaining: 3, day: '', resetAt: '', enabled: true);
    expect(limits.remainingText('zh-Hans'), '今日还可创建 3 次');
    expect(limits.remainingText('en'), '3 creations left today');
    const plan = TacticsPlan(
      id: '1',
      ownerUserId: 'u1',
      name: 'x',
      mapUuid: 'm',
      mapName: 'Ascent',
      side: 'defense',
      category: 'clutch',
      version: 1,
    );
    expect(plan.sideNameFor('zh-Hans'), '防守');
    expect(plan.sideNameFor('en'), 'Defense');
    expect(plan.categoryNameFor('zh-Hans'), '残局');
    expect(plan.categoryNameFor('en'), 'Clutch');
    expect(TacticsPlan.categoryNameForCode('a', 'en'), 'Site A');
    expect(TacticsPlan.categoryNameForCode('nope', 'zh-Hans'), '自定义');
  });

  test('编辑器默认步骤名按 locale 本地化', () {
    expect(TacticsEditorState().pages.first.name, '开局站位');
    expect(TacticsEditorState(locale: 'en').pages.first.name, 'Opening setup');
    final st = TacticsEditorState(locale: 'en');
    st.addPage();
    expect(st.pages[1].name, 'Step 2');
    final stHans = TacticsEditorState(locale: 'zh-Hans');
    stHans.addPage();
    expect(stHans.pages[1].name, '第 2 步');
  });

  test('战术源码无写死中文 (注释除外)', () {
    const files = [
      'lib/pages/tactics_page.dart',
      'lib/pages/tactics_editor_page.dart',
      'lib/models/tactics.dart',
      'lib/widgets/tactics_canvas.dart',
      'lib/state/tactics_editor_state.dart',
    ];
    final cjk = RegExp(r'[\u4e00-\u9fff]');
    for (final f in files) {
      final lines = File(f).readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final trimmed = line.trimLeft();
        if (trimmed.startsWith('//')) continue;
        final code = line.split('//').first;
        expect(cjk.hasMatch(code), isFalse, reason: '$f:${i + 1}: $line');
      }
    }
  });
}
