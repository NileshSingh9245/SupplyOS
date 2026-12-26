import 'package:supabase_flutter/supabase_flutter.dart';

import 'failure.dart';

class SupabaseClientWrapper {
  static final SupabaseClientWrapper _instance = SupabaseClientWrapper._internal();
  factory SupabaseClientWrapper() => _instance;
  SupabaseClientWrapper._internal();

  SupabaseClient? _client;
  bool _initialized = false;

  Future<void> initialize({
    required String supabaseUrl,
    required String supabaseAnonKey,
  }) async {
    if (_initialized) return;
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseAnonKey,
    );
    _client = Supabase.instance.client;
    _initialized = true;
  }

  SupabaseClient get client {
    if (!_initialized || _client == null) {
      throw const AppFailure(FailureKind.configuration);
    }
    return _client!;
  }

  bool get isInitialized => _initialized;

  Future<void> signOut() async {
    if (!_initialized) return;
    await _client?.auth.signOut();
  }
}

extension AuthUserX on User {
  String? get tenantId => userMetadata?['tenant_id'] as String?;
  String? get fullName => userMetadata?['full_name'] as String?;
  String? get role => userMetadata?['role'] as String?;
  String? get customerId => userMetadata?['customer_id'] as String?;
}