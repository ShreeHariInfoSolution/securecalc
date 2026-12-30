import '../../../domain/entities/chat_message.dart';

/// Visual position of a message inside a consecutive same-sender burst.
enum BubbleGroupPosition {
  single,
  first,
  middle,
  last;

  bool get showTail => this == single || this == last;
  bool get isFirst => this == single || this == first;
  bool get isLast => this == single || this == last;
}

/// Computes bubble grouping and tail visibility for chronological chat lists.
abstract final class BubbleGrouping {
  static const Duration defaultMaxGap = Duration(minutes: 5);

  static bool sameLocalDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  /// Whether [earlier] and [later] belong to the same visual bubble burst.
  static bool canGroup(
    ChatMessage earlier,
    ChatMessage later, {
    Duration maxGap = defaultMaxGap,
  }) {
    if (earlier.isSystemMessage || later.isSystemMessage) return false;
    if (earlier.isDeleted || later.isDeleted) return false;
    if (earlier.hasMedia || later.hasMedia) return false;
    if (earlier.senderId != later.senderId) return false;
    if (!sameLocalDay(earlier.timestamp, later.timestamp)) return false;
    return later.timestamp.difference(earlier.timestamp).abs() <= maxGap;
  }

  /// Returns the [BubbleGroupPosition] for a message at [index] in a
  /// chronological list (`0` = oldest, `length - 1` = newest).
  static BubbleGroupPosition positionOf(
    List<ChatMessage> messages,
    int index, {
    Duration maxGap = defaultMaxGap,
  }) {
    return positionForRange(messages, index, index, maxGap: maxGap);
  }

  /// Returns the [BubbleGroupPosition] for a single message or a contiguous
  /// album slice `[startIndex..endIndex]` in a chronological list.
  static BubbleGroupPosition positionForRange(
    List<ChatMessage> messages,
    int startIndex,
    int endIndex, {
    Duration maxGap = defaultMaxGap,
  }) {
    if (startIndex < 0 ||
        endIndex >= messages.length ||
        startIndex > endIndex) {
      return BubbleGroupPosition.single;
    }

    final firstMsg = messages[startIndex];
    final lastMsg = messages[endIndex];
    if (firstMsg.isSystemMessage || lastMsg.isSystemMessage) {
      return BubbleGroupPosition.single;
    }

    final joinedPrev = startIndex > 0 &&
        canGroup(messages[startIndex - 1], firstMsg, maxGap: maxGap);
    final joinedNext = endIndex < messages.length - 1 &&
        canGroup(lastMsg, messages[endIndex + 1], maxGap: maxGap);

    if (joinedPrev && joinedNext) return BubbleGroupPosition.middle;
    if (!joinedPrev && joinedNext) return BubbleGroupPosition.first;
    if (joinedPrev && !joinedNext) return BubbleGroupPosition.last;
    return BubbleGroupPosition.single;
  }
}
