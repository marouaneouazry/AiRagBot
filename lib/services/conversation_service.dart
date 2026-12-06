import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/chat_models.dart';

class ConversationService {
  ConversationService(this.client, this.userId);

  final SupabaseClient client;
  final String userId;

  Future<List<Conversation>> history() async {
    final rows = await client
        .from('conversations')
        .select()
        .eq('user_id', userId)
        .order('updated_at')
        .limit(150);
    return rows.map(Conversation.fromJson).toList();
  }

  Future<void> ensure(
    String id,
    String provider,
    String model,
    String mode,
  ) async {
    await client
        .from('conversations')
        .upsert(
          {
            'id': id,
            'user_id': userId,
            'selected_provider': provider,
            'selected_model': model,
            'mode': mode,
          },
          onConflict: 'id',
          ignoreDuplicates: true,
        );
  }

  Future<List<Message>> messages(String id) async {
    final records = <Message>[];
    var offset = 0;
    while (true) {
      final rows = await client
          .from('messages')
          .select()
          .eq('conversation_id', id)
          .order('position', ascending: true)
          .range(offset, offset + 199);
      records.addAll(rows.map(Message.fromJson));
      if (rows.length < 200) return records;
      offset += rows.length;
    }
  }

  Future<void> rename(String id, String title) => update(id, {'title': title});

  Future<void> update(String id, Json values) async {
    await client
        .from('conversations')
        .update(values)
        .eq('id', id)
        .eq('user_id', userId);
  }

  Future<Json> preferences() async =>
      await client
          .from('user_preferences')
          .select()
          .eq('user_id', userId)
          .maybeSingle() ??
      {};

  Future<void> setPreferences(Json values) async {
    await client.from('user_preferences').upsert({
      'user_id': userId,
      ...values,
    }, onConflict: 'user_id');
  }
}
