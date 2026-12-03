// v1.4.4: MMR v2 by_season 解析 (当前赛季 / 历史最高分开标注) 与
// 好友存储 (Riot ID 规范化 / 去重 / 移除). 不发网络请求.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/friends_store.dart';
import 'package:valorant_pro_tracker/services/models.dart';

void main() {
  group('PlayerProfile.withMmr (MMR v2 by_season)', () {
    test('current season and peak rank are separate fields', () {
      final base = PlayerProfile.fromAccountJson({
        'data': {
          'name': 'KiasaaToT',
          'tag': 'impig',
          'puuid': 'puuid-1',
          'account_level': 523,
        },
      });
      final prof = base.withMmr({
        'data': {
          'current_data': {
            'currenttier': 26,
            'ranking_in_tier': 55,
            'mmr_change_to_last_game': 18,
            'elo': 1234,
            'season_id': 'season-current',
          },
          'highest_rank': {
            'tier': 27,
            'season': 'season-old',
          },
          'by_season': {
            'season-current': {
              'wins': 30,
              'number_of_games': 50,
              'final_rank': 26,
            },
            'season-old': {
              'wins': 10,
              'number_of_games': 12,
              'final_rank': 27,
            },
          },
        },
      });
      expect(prof.currentTierName, 'Immortal 3');
      expect(prof.rankingInTier, 55);
      expect(prof.peakTierName, 'Radiant');
      expect(prof.peakSeasonId, 'season-old');
      expect(prof.currentSeasonId, 'season-current');
      expect(prof.currentSeason?.finalRankName, 'Immortal 3');
      expect(prof.currentSeason?.wins, 30);
      expect(prof.currentSeason?.games, 50);
      expect(prof.currentSeason?.winRate, closeTo(0.6, 0.001));
    });

    test('missing mmr data stays null, never faked', () {
      final base = PlayerProfile.fromAccountJson({
        'data': {'name': 'A', 'tag': 'B', 'puuid': 'p'},
      });
      final prof = base.withMmr({'data': {}});
      expect(prof.currentTierName, isNull);
      expect(prof.currentSeason, isNull);
      expect(prof.peakTierName, isNull);
    });
  });

  group('FriendsStore', () {
    test('normalize validates Riot ID format', () {
      expect(FriendsStore.normalize('KiasaaToT#impig'), 'KiasaaToT#impig');
      expect(FriendsStore.normalize('  KiasaaToT # impig  '),
          'KiasaaToT#impig');
      expect(FriendsStore.normalize('NoTag'), isNull);
      expect(FriendsStore.normalize('#impig'), isNull);
      expect(FriendsStore.normalize('Name#'), isNull);
      expect(FriendsStore.normalize('A#B#C'), isNull);
    });

    test('add dedupes case-insensitively, remove works', () {
      var friends = <String>[];
      friends = FriendsStore.add(friends, 'KiasaaToT#impig');
      friends = FriendsStore.add(friends, 'KIASAATOT#IMPIG');
      expect(friends.length, 1);
      friends = FriendsStore.add(friends, 'Other#1234');
      expect(friends.length, 2);
      friends = FriendsStore.remove(friends, 'KIASAATOT#IMPIG');
      expect(friends, ['Other#1234']);
    });

    test('persists to SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await FriendsStore.save(prefs, ['KiasaaToT#impig']);
      expect(FriendsStore.load(prefs), ['KiasaaToT#impig']);
    });
  });
}
