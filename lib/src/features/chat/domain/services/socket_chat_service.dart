import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:socket_io_client/socket_io_client.dart' as IO;

import '../models/server_models.dart';
import 'call_service.dart';
import 'presence_store.dart';
import 'server_api_service.dart';

/// Manages real-time Socket.IO connection to https://synqerp.com/calculatorchat/
class SocketChatService {
  SocketChatService._();

  static final SocketChatService instance = SocketChatService._();

  IO.Socket? _socket;
  IO.Socket? get rawSocket => _socket;

  bool isDuressModeActive = false;

  @visibleForTesting
  AppLifecycleState? debugLifecycleStateOverride;

  /// Only allows keeping a Socket.IO connection open when the user is
  /// genuinely inside the unlocked chat vault in foreground, or during an
  /// active/connecting/ringing call.
  ///
  /// When the app is backgrounded, terminated/woken by a push notification,
  /// or sitting locked on the Calculator / Bootstrap screen, the socket must
  /// remain disconnected so the server never marks the user as "online" for
  /// a few seconds upon background message delivery.
  bool canConnectSocket({bool forceForCall = false}) {
    if (forceForCall || CallService.instance.state != CallState.idle) {
      return true;
    }
    if (isDuressModeActive) {
      return false;
    }
    final state =
        debugLifecycleStateOverride ?? WidgetsBinding.instance.lifecycleState;
    if (state != AppLifecycleState.resumed) {
      return false;
    }
    if (CallService.instance.isCalculatorVisibleNotifier.value) {
      return false;
    }
    return true;
  }

  void _emitOnlineIfForeground() {
    if (!canConnectSocket()) {
      debugPrint(
        '[SOCKET] Skipping online presence (lifecycle=${debugLifecycleStateOverride ?? WidgetsBinding.instance.lifecycleState}, '
        'calcVisible=${CallService.instance.isCalculatorVisibleNotifier.value}, '
        'duress=$isDuressModeActive, callState=${CallService.instance.state})',
      );
      return;
    }
    try {
      _socket?.emit('presence', {'status': 'online', 'is_online': true});
      _socket?.emit('user_online', {'is_online': true});
    } catch (_) {}
  }

  // Stream controllers for incoming server events
  final _messageStreamController =
      StreamController<ServerMessageModel>.broadcast();
  final _messageEditedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _messageDeletedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _messageSavedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _messageReactionStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _readStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _deliveredStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _typingStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _presenceStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _liveLocationUpdateStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _liveLocationEndedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _chatCreatedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupCreatedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupAddedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupUpdatedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _chatUpdatedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupMembersUpdatedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupRoleUpdatedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupJoinRequestStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupJoinRequestReviewedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _groupRemovedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _subscriptionUpdatedStreamController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _reconnectedStreamController = StreamController<void>.broadcast();

  bool _hasConnectedOnce = false;

  Stream<ServerMessageModel> get onNewMessage =>
      _messageStreamController.stream;
  Stream<Map<String, dynamic>> get onMessageEdited =>
      _messageEditedStreamController.stream;
  Stream<Map<String, dynamic>> get onMessageDeleted =>
      _messageDeletedStreamController.stream;
  Stream<Map<String, dynamic>> get onMessageSaved =>
      _messageSavedStreamController.stream;
  Stream<Map<String, dynamic>> get onMessageReaction =>
      _messageReactionStreamController.stream;
  Stream<Map<String, dynamic>> get onRead => _readStreamController.stream;
  Stream<Map<String, dynamic>> get onDelivered =>
      _deliveredStreamController.stream;
  Stream<Map<String, dynamic>> get onTyping => _typingStreamController.stream;
  Stream<Map<String, dynamic>> get onPresence =>
      _presenceStreamController.stream;
  Stream<Map<String, dynamic>> get onLiveLocationUpdate =>
      _liveLocationUpdateStreamController.stream;
  Stream<Map<String, dynamic>> get onLiveLocationEnded =>
      _liveLocationEndedStreamController.stream;
  Stream<Map<String, dynamic>> get onChatCreated =>
      _chatCreatedStreamController.stream;
  Stream<Map<String, dynamic>> get onGroupCreated =>
      _groupCreatedStreamController.stream;
  Stream<Map<String, dynamic>> get onGroupAdded =>
      _groupAddedStreamController.stream;
  Stream<Map<String, dynamic>> get onGroupUpdated =>
      _groupUpdatedStreamController.stream;
  Stream<Map<String, dynamic>> get onChatUpdated =>
      _chatUpdatedStreamController.stream;
  Stream<Map<String, dynamic>> get onGroupMembersUpdated =>
      _groupMembersUpdatedStreamController.stream;
  Stream<Map<String, dynamic>> get onGroupRoleUpdated =>
      _groupRoleUpdatedStreamController.stream;
  Stream<Map<String, dynamic>> get onGroupJoinRequest =>
      _groupJoinRequestStreamController.stream;
  Stream<Map<String, dynamic>> get onGroupJoinRequestReviewed =>
      _groupJoinRequestReviewedStreamController.stream;
  Stream<Map<String, dynamic>> get onGroupRemoved =>
      _groupRemovedStreamController.stream;
  Stream<Map<String, dynamic>> get onSubscriptionUpdated =>
      _subscriptionUpdatedStreamController.stream;
  Stream<void> get onReconnected => _reconnectedStreamController.stream;

  bool get isConnected => _socket?.connected == true;

  /// Connection state notifier for real-time online/offline UI updates
  final ValueNotifier<bool> connectionStateNotifier =
      ValueNotifier<bool>(false);

  /// Connects to the backend Socket.IO endpoint using the active JWT.
  void connect({bool forceForCall = false}) {
    final token = ServerApiService.instance.authToken;
    if (token == null || token.isEmpty) {
      debugPrint('[SOCKET] No auth token found. Connection deferred.');
      disconnect();
      return;
    }

    if (!canConnectSocket(forceForCall: forceForCall)) {
      debugPrint(
        '[SOCKET] Connection deferred (lifecycle=${debugLifecycleStateOverride ?? WidgetsBinding.instance.lifecycleState}, '
        'calcVisible=${CallService.instance.isCalculatorVisibleNotifier.value}, '
        'duress=$isDuressModeActive, callState=${CallService.instance.state}).',
      );
      if (_socket != null) {
        disconnect();
      }
      return;
    }

    if (_socket != null) {
      final currentSocketToken = _socket!.io.options?['auth']?['token'];
      if (currentSocketToken == token && _socket!.connected) {
        debugPrint('[SOCKET] Already connected with active user token. Re-emitting presence...');
        connectionStateNotifier.value = true;
        _emitOnlineIfForeground();
        return;
      }
      if (currentSocketToken == token &&
          (forceForCall || CallService.instance.state != CallState.idle)) {
        debugPrint('[SOCKET] Reconnecting existing socket immediately for active call...');
        _socket!.connect();
        return;
      }
      debugPrint(
        '[SOCKET] Token changed or socket inactive. Reconnecting socket for active user...',
      );
      disconnect();
    }

    debugPrint('[SOCKET] Connecting to http://synqerp.com:3000...');

    _socket = IO.io(
      'http://synqerp.com:3000',
      IO.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .setAuth({'token': token, 'chat_theme_version': 1})
          .enableReconnection()
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(4000)
          .setTimeout(10000)
          .disableAutoConnect()
          .build(),
    );

    _socket!.onConnect((_) {
      if (!canConnectSocket()) {
        debugPrint(
          '[SOCKET] Connected while backgrounded or locked; disconnecting immediately.',
        );
        disconnect();
        return;
      }
      debugPrint('[SOCKET] Connected successfully! Socket ID: ${_socket!.id}');
      connectionStateNotifier.value = true;
      PresenceStore.instance.startTimer();
      _emitOnlineIfForeground();
      if (_hasConnectedOnce) {
        _reconnectedStreamController.add(null);
      }
      _hasConnectedOnce = true;
      unawaited(CallService.instance.init().then((_) {
        if (_socket != null) CallService.instance.attachSocket(_socket!);
      }));
    });

    _socket!.onDisconnect((reason) {
      debugPrint('[SOCKET] Disconnected from server. Reason: $reason');
      connectionStateNotifier.value = false;
      CallService.instance.handleSocketDisconnected();
    });

    _socket!.onConnectError((error) {
      debugPrint('[SOCKET] Connection Error Details: $error');
      connectionStateNotifier.value = false;
    });

    _socket!.onError((err) {
      debugPrint('[SOCKET] General Socket Error Details: $err');
      connectionStateNotifier.value = false;
    });

    // ─── Server -> Client Event Listeners ────────────────────────────────────

    final Set<int> recentlyProcessedMessageIds = <int>{};

    void handleNewMessage(dynamic data) {
      debugPrint('[SOCKET] Incoming message event: $data');
      final eventData = data is List && data.isNotEmpty ? data.first : data;
      if (eventData is Map) {
        try {
          var payload = Map<String, dynamic>.from(eventData);
          // Unwrap common API/socket envelopes until we reach the message row.
          for (var depth = 0; depth < 4; depth++) {
            if (payload['id'] != null ||
                payload['message_id'] != null ||
                payload['messageId'] != null) {
              break;
            }
            if (payload['data'] is Map) {
              payload = Map<String, dynamic>.from(payload['data'] as Map);
            } else if (payload['message'] is Map) {
              payload = Map<String, dynamic>.from(payload['message'] as Map);
            } else {
              break;
            }
          }
          final rawId = payload['id'] ?? payload['message_id'] ?? payload['messageId'];
          final msgId = int.tryParse(rawId?.toString() ?? '');
          if (msgId == null) {
            debugPrint('[SOCKET] Incoming message payload has no message id.');
            return;
          }
          if (recentlyProcessedMessageIds.contains(msgId)) {
            debugPrint('[SOCKET] Duplicate socket message event ignored for id: $msgId');
            return;
          }
          recentlyProcessedMessageIds.add(msgId);
          if (recentlyProcessedMessageIds.length > 200) {
            recentlyProcessedMessageIds.remove(recentlyProcessedMessageIds.first);
          }

          _messageStreamController.add(ServerMessageModel.fromJson(payload));
        } catch (error) {
          debugPrint('[SOCKET] Could not parse incoming message: $error');
        }
      }
    }

    _socket!.on('realtime.newMessage', handleNewMessage);
    _socket!.on('new_message', handleNewMessage);
    _socket!.on('newMessage', handleNewMessage);
    _socket!.on('message_new', handleNewMessage);

    // Socket.IO catch-all listener for non-standard event names across backend deployments.
    _socket!.onAny((event, data) {
      final eventName = event.toString();
      final normalized = eventName.toLowerCase();
      debugPrint('[SOCKET] Server event: $eventName');
      final eventData = data is List && data.isNotEmpty ? data.first : data;
      if (eventData is Map) {
        final mapData = Map<String, dynamic>.from(eventData);
        if (normalized.contains('typing') && eventName != 'typing') {
          _typingStreamController.add(mapData);
        }
        if ((normalized.contains('presence') ||
                normalized.contains('online') ||
                normalized.contains('offline')) &&
            eventName != 'presence') {
          _presenceStreamController.add(mapData);
        }
        if (normalized.contains('message') &&
            !normalized.contains('edit') &&
            !normalized.contains('delet') &&
            !normalized.contains('reaction') &&
            !normalized.contains('read') &&
            !normalized.contains('save') &&
            !normalized.contains('saved') &&
            !normalized.contains('pin') &&
            !normalized.contains('mute') &&
            !normalized.contains('deliver') &&
            !normalized.contains('newmessage') &&
            !normalized.contains('new_message') &&
            eventName != 'realtime.newMessage' &&
            eventName != 'new_message' &&
            eventName != 'newMessage' &&
            eventName != 'message_new') {
          handleNewMessage(data);
        }
      }
    });

    // 2. Message Edited
    _socket!.on('message_edited', (data) {
      debugPrint('[SOCKET] Event message_edited: $data');
      if (data is Map) {
        _messageEditedStreamController.add(Map<String, dynamic>.from(data));
      }
    });

    // 3. Message Deleted
    _socket!.on('message_deleted', (data) {
      debugPrint('[SOCKET] Event message_deleted: $data');
      if (data is Map) {
        _messageDeletedStreamController.add(Map<String, dynamic>.from(data));
      }
    });

    // 3b. Message Saved
    _socket!.on('message_saved', (data) {
      debugPrint('[SOCKET] Event message_saved: $data');
      if (data is Map) {
        _messageSavedStreamController.add(Map<String, dynamic>.from(data));
      }
    });
    _socket!.on('message_unsaved', (data) {
      debugPrint('[SOCKET] Event message_unsaved: $data');
      if (data is Map) {
        _messageSavedStreamController.add(Map<String, dynamic>.from(data));
      }
    });

    // 4. Message Reaction
    void handleReaction(dynamic data) {
      debugPrint('[SOCKET] Event message_reaction: $data');
      final eventData = data is List && data.isNotEmpty ? data.first : data;
      if (eventData is Map) {
        _messageReactionStreamController.add(
          Map<String, dynamic>.from(eventData),
        );
      }
    }

    _socket!.on('message_reaction', handleReaction);
    _socket!.on('react_message', handleReaction);
    _socket!.on('message:reaction', handleReaction);

    // 5. Messages Read
    void handleRead(dynamic data) {
      debugPrint('[SOCKET] Event messages_read: $data');
      final eventData = data is List && data.isNotEmpty ? data.first : data;
      if (eventData is Map) {
        var payload = Map<String, dynamic>.from(eventData);
        if (payload['data'] is Map) {
          final inner = Map<String, dynamic>.from(payload['data'] as Map);
          inner.addAll(payload..remove('data'));
          payload = inner;
        }
        _readStreamController.add(payload);
      }
    }

    _socket!.on('messages_read', handleRead);
    _socket!.on('message_read', handleRead);
    _socket!.on('read', handleRead);
    _socket!.on('message:read', handleRead);
    _socket!.on('messages:read', handleRead);
    _socket!.on('read_status', handleRead);

    // 5b. Messages Delivered
    void handleDelivered(dynamic data) {
      debugPrint('[SOCKET] Event messages_delivered: $data');
      final eventData = data is List && data.isNotEmpty ? data.first : data;
      if (eventData is Map) {
        var payload = Map<String, dynamic>.from(eventData);
        if (payload['data'] is Map) {
          final inner = Map<String, dynamic>.from(payload['data'] as Map);
          inner.addAll(payload..remove('data'));
          payload = inner;
        }
        _deliveredStreamController.add(payload);
      }
    }

    _socket!.on('messages_delivered', handleDelivered);
    _socket!.on('message_delivered', handleDelivered);
    _socket!.on('delivered', handleDelivered);

    // 5c. Subscription / Call Quota Updated
    _socket!.on('subscription_updated', (data) {
      debugPrint('[SOCKET] Event subscription_updated: $data');
      final eventData = data is List && data.isNotEmpty ? data.first : data;
      if (eventData is Map) {
        var payload = Map<String, dynamic>.from(eventData);
        if (payload['data'] is Map &&
            !payload.containsKey('subscription') &&
            !payload.containsKey('is_pro')) {
          payload = Map<String, dynamic>.from(payload['data'] as Map);
        }
        _subscriptionUpdatedStreamController.add(payload);
      }
    });
    _socket!.on('message:delivered', handleDelivered);
    _socket!.on('messages:delivered', handleDelivered);
    _socket!.on('delivery_status', handleDelivered);

    // 6. Typing Indicator
    _socket!.on('typing', (data) {
      debugPrint('[SOCKET] Event typing: $data');
      if (data is Map) {
        _typingStreamController.add(Map<String, dynamic>.from(data));
      }
    });

    // 7. User Presence
    _socket!.on('presence', (data) {
      debugPrint('[SOCKET] Event presence: $data');
      if (data is Map) {
        final mapData = Map<String, dynamic>.from(data);
        PresenceStore.instance.updatePresence(mapData);
        _presenceStreamController.add(mapData);
      }
    });

    // 8. Live Location Updates & Ended Events
    void handleLiveLocationUpdate(dynamic data) {
      debugPrint('[SOCKET] Event live_location_update: $data');
      if (data is Map) {
        _liveLocationUpdateStreamController.add(Map<String, dynamic>.from(data));
      }
    }

    void handleLiveLocationEnded(dynamic data) {
      debugPrint('[SOCKET] Event live_location_ended: $data');
      if (data is Map) {
        _liveLocationEndedStreamController.add(Map<String, dynamic>.from(data));
      }
    }

    _socket!.on('live_location_update', handleLiveLocationUpdate);
    _socket!.on('liveLocationUpdate', handleLiveLocationUpdate);
    _socket!.on('live_location_ended', handleLiveLocationEnded);
    _socket!.on('liveLocationEnded', handleLiveLocationEnded);

    // 9. Group & Chat Lifecycle Events
    Map<String, dynamic>? unwrapMap(dynamic data) {
      final eventData = data is List && data.isNotEmpty ? data.first : data;
      if (eventData is Map) {
        return Map<String, dynamic>.from(eventData);
      }
      return null;
    }

    _socket!.on('chat_created', (data) {
      debugPrint('[SOCKET] Event chat_created: $data');
      final m = unwrapMap(data);
      if (m != null) _chatCreatedStreamController.add(m);
    });
    _socket!.on('group_created', (data) {
      debugPrint('[SOCKET] Event group_created: $data');
      final m = unwrapMap(data);
      if (m != null) _groupCreatedStreamController.add(m);
    });
    _socket!.on('group_added', (data) {
      debugPrint('[SOCKET] Event group_added: $data');
      final m = unwrapMap(data);
      if (m != null) _groupAddedStreamController.add(m);
    });
    _socket!.on('group_updated', (data) {
      debugPrint('[SOCKET] Event group_updated: $data');
      final m = unwrapMap(data);
      if (m != null) _groupUpdatedStreamController.add(m);
    });
    _socket!.on('chat_updated', (data) {
      debugPrint('[SOCKET] Event chat_updated: $data');
      final m = unwrapMap(data);
      if (m != null) _chatUpdatedStreamController.add(m);
    });
    _socket!.on('group_members_updated', (data) {
      debugPrint('[SOCKET] Event group_members_updated: $data');
      final m = unwrapMap(data);
      if (m != null) _groupMembersUpdatedStreamController.add(m);
    });
    _socket!.on('group_role_updated', (data) {
      debugPrint('[SOCKET] Event group_role_updated: $data');
      final m = unwrapMap(data);
      if (m != null) _groupRoleUpdatedStreamController.add(m);
    });
    _socket!.on('group_join_request', (data) {
      debugPrint('[SOCKET] Event group_join_request: $data');
      final m = unwrapMap(data);
      if (m != null) _groupJoinRequestStreamController.add(m);
    });
    _socket!.on('group_join_request_reviewed', (data) {
      debugPrint('[SOCKET] Event group_join_request_reviewed: $data');
      final m = unwrapMap(data);
      if (m != null) _groupJoinRequestReviewedStreamController.add(m);
    });
    _socket!.on('group_removed', (data) {
      debugPrint('[SOCKET] Event group_removed: $data');
      final m = unwrapMap(data);
      if (m != null) _groupRemovedStreamController.add(m);
    });

    _socket!.connect();
  }

  void disconnectIfNotAllowed() {
    if (!canConnectSocket()) {
      disconnect();
    }
  }

  /// Forces a fresh Socket.IO connection during an active call when the
  /// previous TCP socket became stale/half-open across a network transition.
  void reconnectForCall() {
    if (CallService.instance.state == CallState.idle) return;
    final token = ServerApiService.instance.authToken;
    if (token == null || token.isEmpty) return;
    debugPrint('[SOCKET] Recycling stale socket during active call...');
    disconnect();
    connect(forceForCall: true);
  }

  void disconnect() {
    _hasConnectedOnce = false;
    connectionStateNotifier.value = false;
    PresenceStore.instance.stopTimer();
    if (_socket != null && _socket!.connected) {
      try {
        _socket!.emit('presence', {'status': 'offline', 'is_online': false});
        _socket!.emit('user_offline', {'is_online': false});
      } catch (_) {}
    }
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
  }

  // ─── Client -> Server Events ───────────────────────────────────────────────

  /// send_message: chat_head_id, message, reply_to_id?, client_id, file_path?, file_name?, file_type?, links?
  Future<Map<String, dynamic>?> sendMessage({
    required int chatId,
    required String message,
    String? filePath,
    String? fileName,
    String? fileType,
    int? replyToId,
    String? clientId,
    List<Map<String, String>>? links,
  }) async {
    if (!isConnected) {
      debugPrint('[SOCKET] Not connected. Cannot emit send_message.');
      return null;
    }

    final payload = <String, dynamic>{
      'chat_head_id': chatId,
      'chat_id': chatId,
      'message': message,
      'ciphertext': message,
      'text': message,
      'content': message,
      'client_id': clientId ?? 'local_${DateTime.now().millisecondsSinceEpoch}',
      if (replyToId != null) 'reply_to_id': replyToId,
      if (filePath != null) 'file_path': filePath,
      if (fileName != null) 'file_name': fileName,
      if (fileType != null) 'file_type': fileType,
      if (links != null && links.isNotEmpty) 'links': links,
    };
    debugPrint('[SOCKET] Emitting send_message: $payload');
    _socket!.emit('send_message', payload);
    return {'status': 'emitted', ...payload};
  }

  /// edit_message: message_id, message
  void editMessage({required int messageId, required String message}) {
    if (!isConnected) return;

    final payload = <String, dynamic>{
      'message_id': messageId,
      'id': messageId,
      'message': message,
      'ciphertext': message,
      'text': message,
      'content': message,
    };
    debugPrint('[SOCKET] Emitting edit_message: $payload');
    _socket!.emit('edit_message', payload);
  }

  /// delete_message: message_id
  void deleteMessage({required int messageId, int type = 1}) {
    if (!isConnected) return;

    final payload = <String, dynamic>{
      'message_id': messageId,
      'id': messageId,
      'type': type,
      'delete_type': type,
    };
    debugPrint('[SOCKET] Emitting delete_message: $payload');
    _socket!.emit('delete_message', payload);
  }

  /// react_message: message_id, chat_react
  void reactMessage({required int messageId, required String chatReact}) {
    if (!isConnected) return;

    final payload = <String, dynamic>{
      'message_id': messageId,
      'chat_react': chatReact,
      'reaction': chatReact,
    };
    debugPrint('[SOCKET] Emitting react_message: $payload');
    _socket!.emit('react_message', payload);
  }

  /// mark_read: chat_head_id
  void markRead({required int chatHeadId}) {
    if (!isConnected) return;

    final payload = <String, dynamic>{
      'chat_head_id': chatHeadId,
      'chat_id': chatHeadId,
      'user_id': ServerApiService.instance.currentUserId,
      'last_read_at': DateTime.now().toUtc().toIso8601String(),
    };
    debugPrint('[SOCKET] Emitting mark_read: $payload');
    _socket!.emit('mark_read', payload);
    _socket!.emit('messages_read', payload);
    _socket!.emit('message_read', payload);
  }

  void markDelivered({required int chatHeadId, int? messageId}) {
    if (!isConnected) return;

    final payload = <String, dynamic>{
      'chat_head_id': chatHeadId,
      'chat_id': chatHeadId,
      'user_id': ServerApiService.instance.currentUserId,
    };
    if (messageId != null && messageId > 0) {
      payload['message_id'] = messageId;
    }
    debugPrint('[SOCKET] Emitting mark_delivered: $payload');
    _socket!.emit('mark_delivered', payload);
    _socket!.emit('messages_delivered', payload);
    _socket!.emit('message_delivered', payload);
  }

  /// typing: chat_head_id, is_typing
  void sendTyping({required int chatHeadId, required bool isTyping}) {
    if (!isConnected) return;

    final payload = <String, dynamic>{
      'chat_head_id': chatHeadId,
      'chat_id': chatHeadId,
      'is_typing': isTyping,
      'typing': isTyping,
    };
    debugPrint('[SOCKET] Emitting typing: $payload');
    _socket!.emit('typing', payload);
  }
}
