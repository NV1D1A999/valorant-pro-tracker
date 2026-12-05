// 战术地图 MVP (2.0.0 D) 单元测试: 模型校验、编辑器状态 (撤销/重做、
// 上限、爆能器、技能绑定、路线插值)、限额文案、幂等键格式.
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/models/tactics.dart';
import 'package:valorant_pro_tracker/services/tactics_assets.dart';
import 'package:valorant_pro_tracker/state/tactics_editor_state.dart';

TacticsAgentInfo _agent(String uuid, String name) => TacticsAgentInfo(
      uuid: uuid,
      displayName: name,
      iconUrl: 'https://example.invalid/$uuid.png',
      role: 'Duelist',
      abilities: [
        const TacticsAbilityInfo(slot: 0, displayName: '技能一', iconUrl: 'https://example.invalid/a0.png', description: ''),
        const TacticsAbilityInfo(slot: 3, displayName: '大招', iconUrl: 'https://example.invalid/a3.png', description: ''),
      ],
    );

TacticsPlayer _player(String id, String side, String agentUuid) => TacticsPlayer(
      id: id,
      side: side,
      agentUuid: agentUuid,
      agentName: agentUuid,
      x: 0.5,
      y: 0.5,
    );

void main() {
  group('TacticsPageData.validate', () {
    test('空步骤通过', () {
      expect(const TacticsPageData().validate(), isNull);
    });

    test('每队最多 5 人', () {
      final players = List.generate(6, (i) => _player('p$i', 'ally', 'agent-$i'));
      expect(TacticsPageData(players: players).validate(), 'tooManyPlayers');
      final ok = List.generate(5, (i) => _player('p$i', 'ally', 'agent-$i'));
      expect(TacticsPageData(players: ok).validate(), isNull);
    });

    test('同一步最多 1 人带爆能器', () {
      final players = [
        _player('p1', 'ally', 'a1').copyWith(hasSpike: true),
        _player('p2', 'ally', 'a2').copyWith(hasSpike: true),
      ];
      expect(TacticsPageData(players: players).validate(), 'tooManySpikes');
    });

    test('技能标记的特工必须已放置', () {
      const data = TacticsPageData(
        players: [],
        abilities: [TacticsAbility(id: 'a1', agentUuid: 'ghost', abilitySlot: 0, x: 0.5, y: 0.5)],
      );
      expect(data.validate(), 'abilityAgentNotPlaced');
    });

    test('路线至少 2 个点, 点须在地图内', () {
      const bad = TacticsPageData(routes: [TacticsRoute(id: 'r1', points: [TacticsPoint(0.5, 0.5)])]);
      expect(bad.validate(), 'routeTooShort');
      const out = TacticsPageData(routes: [
        TacticsRoute(id: 'r1', points: [TacticsPoint(0.5, 0.5), TacticsPoint(1.5, 0.5)]),
      ]);
      expect(out.validate(), 'routePointOutOfBounds');
    });

    test('空文字标记不通过', () {
      const data = TacticsPageData(
        drawings: [TacticsDrawing(id: 'd1', kind: 'text', x: 0.5, y: 0.5, text: '  ')],
      );
      expect(data.validate(), 'textEmpty');
    });
  });

  group('路线插值 playerPositionAt', () {
    test('沿折线按弧长匀速移动', () {
      const data = TacticsPageData(
        players: [TacticsPlayer(id: 'p1', side: 'ally', agentUuid: 'a', agentName: 'Jett', x: 0, y: 0)],
        routes: [
          TacticsRoute(id: 'r1', playerId: 'p1', points: [TacticsPoint(0, 0), TacticsPoint(1, 0), TacticsPoint(1, 1)]),
        ],
      );
      final start = data.playerPositionAt('p1', 0);
      expect(start.x, 0);
      expect(start.y, 0);
      final mid = data.playerPositionAt('p1', 0.5);
      expect(mid.x, closeTo(1, 0.001));
      expect(mid.y, closeTo(0, 0.001));
      final end = data.playerPositionAt('p1', 1);
      expect(end.x, closeTo(1, 0.001));
      expect(end.y, closeTo(1, 0.001));
    });

    test('无路线时返回原位置', () {
      const data = TacticsPageData(
        players: [TacticsPlayer(id: 'p1', side: 'ally', agentUuid: 'a', agentName: 'Jett', x: 0.3, y: 0.7)],
      );
      final pos = data.playerPositionAt('p1', 0.5);
      expect(pos.x, 0.3);
      expect(pos.y, 0.7);
    });
  });

  group('TacticsEditorState', () {
    test('放置每队上限 5 人, 第 6 人返回错误且不加入', () {
      final st = TacticsEditorState();
      for (var i = 0; i < 5; i++) {
        expect(st.addPlayer(_agent('agent-$i', 'A$i'), 0.1 * i, 0.5), isNull);
      }
      expect(st.addPlayer(_agent('agent-5', 'A5'), 0.5, 0.5), 'tooManyPlayers');
      expect(st.currentData.players.length, 5);
    });

    test('爆能器同一步只能 1 人', () {
      final st = TacticsEditorState();
      st.addPlayer(_agent('a1', 'Jett'), 0.3, 0.5);
      st.addPlayer(_agent('a2', 'Sova'), 0.4, 0.5);
      final p1 = st.currentData.players[0].id;
      final p2 = st.currentData.players[1].id;
      expect(st.toggleSpike(p1), isNull);
      expect(st.toggleSpike(p2), 'tooManySpikes');
      expect(st.currentData.players.where((p) => p.hasSpike).length, 1);
    });

    test('撤销/重做恢复放置与删除', () {
      final st = TacticsEditorState();
      st.addPlayer(_agent('a1', 'Jett'), 0.3, 0.5);
      expect(st.currentData.players.length, 1);
      st.undo();
      expect(st.currentData.players.length, 0);
      st.redo();
      expect(st.currentData.players.length, 1);
      final id = st.currentData.players[0].id;
      st.removePlayer(id);
      expect(st.currentData.players.length, 0);
      st.undo();
      expect(st.currentData.players.length, 1);
    });

    test('技能标记须先放置该特工; 更换特工清除其技能标记', () {
      final st = TacticsEditorState();
      final jett = _agent('jett', 'Jett');
      expect(st.addAbility(jett, 0, 0.5, 0.5), 'abilityAgentNotPlaced');
      st.addPlayer(jett, 0.3, 0.5);
      expect(st.addAbility(jett, 0, 0.5, 0.5), isNull);
      expect(st.currentData.abilities.length, 1);
      final playerId = st.currentData.players[0].id;
      st.replacePlayerAgent(playerId, _agent('sova', 'Sova'));
      expect(st.currentData.abilities.length, 0);
    });

    test('删除玩家同时清除其路线', () {
      final st = TacticsEditorState();
      st.addPlayer(_agent('a1', 'Jett'), 0.1, 0.1);
      final id = st.currentData.players[0].id;
      st.addRoute([const TacticsPoint(0.1, 0.1), const TacticsPoint(0.9, 0.9)], playerId: id);
      expect(st.currentData.routes.length, 1);
      st.removePlayer(id);
      expect(st.currentData.routes.length, 0);
    });

    test('新步骤继承上一步站位; 步骤切换与删除', () {
      final st = TacticsEditorState();
      st.addPlayer(_agent('a1', 'Jett'), 0.3, 0.5);
      st.addPage();
      expect(st.pages.length, 2);
      expect(st.currentPageIndex, 1);
      expect(st.currentData.players.length, 1);
      st.setPage(0);
      expect(st.currentPageIndex, 0);
      st.removePage(1);
      expect(st.pages.length, 1);
    });

    test('JSON 往返不丢数据', () {
      final st = TacticsEditorState();
      st.addPlayer(_agent('a1', 'Jett'), 0.3, 0.5);
      final json = st.toSavePages().map((p) => p.toJson()).toList();
      final restored = json.map((j) => TacticsPage.fromJson({'id': 'x', 'pageIndex': 0, ...j})).toList();
      expect(restored[0].data.players.length, 1);
      expect(restored[0].data.players[0].agentName, 'Jett');
    });
  });

  group('TacticsLimits / 幂等键', () {
    test('remainingText 按限额显示', () {
      const limits = TacticsLimits(plan: 'free', limit: 5, used: 2, remaining: 3, day: '2026-12-04', resetAt: '', enabled: true);
      expect(limits.remainingText('zh-Hans'), '今日还可创建 3 次');
      expect(limits.remainingText('en'), '3 creations left today');
      const unlimited = TacticsLimits(plan: 'pro', limit: null, used: 0, remaining: null, day: '', resetAt: '', enabled: false);
      expect(unlimited.remainingText('zh-Hans'), '今日新建次数不限');
      expect(unlimited.remainingText('en'), 'Unlimited creations today');
    });

    test('幂等键是 UUID 格式', () {
      final key = newIdempotencyKey();
      expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(key), isTrue);
      expect(newIdempotencyKey(), isNot(key));
    });

    test('分类与阵营中文名', () {
      const plan = TacticsPlan(
        id: '1',
        ownerUserId: 'u1',
        name: 'x',
        mapUuid: 'm',
        mapName: 'Ascent',
        side: 'attack',
        category: 'fake',
        version: 1,
      );
      expect(plan.categoryNameFor('zh-Hans'), '假打');
      expect(plan.sideNameFor('zh-Hans'), '进攻');
      expect(plan.categoryNameFor('en'), 'Fake');
      expect(plan.sideNameFor('en'), 'Attack');
      expect(plan.canEdit, isTrue);
    });
  });
}
