import 'package:supabase_flutter/supabase_flutter.dart';

typedef ProfileName = ({String? firstName, String? lastName});

class ProfileRepository {
  const ProfileRepository(this._client);

  final SupabaseClient _client;

  Future<ProfileName> load(String accountId) async {
    await _client
        .rpc<void>('ensure_my_profile')
        .setHeader('Authorization', _authorization(accountId));
    final row = await _client
        .rpc('get_my_profile')
        .single()
        .setHeader('Authorization', _authorization(accountId));
    return _readName(row);
  }

  Future<ProfileName> save(
    String accountId,
    String firstName,
    String lastName,
  ) async {
    final row = await _client
        .rpc(
          'update_my_profile',
          params: {'p_first_name': firstName, 'p_last_name': lastName},
        )
        .single()
        .setHeader('Authorization', _authorization(accountId));
    return _readName(row);
  }

  String _authorization(String accountId) {
    final session = _client.auth.currentSession;
    if (session == null || session.isExpired || session.user.id != accountId) {
      throw StateError('Profile session is unavailable');
    }

    // Use the account that owns the form even if the active SDK session
    // changes before the request is sent. The database derives the UID.
    return 'Bearer ${session.accessToken}';
  }

  ProfileName _readName(Map<String, dynamic> row) => (
    firstName: row['first_name'] as String?,
    lastName: row['last_name'] as String?,
  );
}
