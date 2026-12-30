/// Base network exception.
class NetworkException implements Exception {
  final String message;
  NetworkException([
    this.message = 'Network error occurred. Please check your connection.',
  ]);

  @override
  String toString() => message;
}

/// Exception thrown when API returns a non-200 status code.
class ApiException implements Exception {
  final int statusCode;
  final String message;
  final String? code;

  ApiException({
    required this.statusCode,
    required this.message,
    this.code,
  });

  bool get isUnauthorized => statusCode == 401;
  bool get isConflict => statusCode == 409;
  bool get isRateLimited => statusCode == 429;
  bool get isProRequired =>
      code == 'PRO_REQUIRED' ||
      (statusCode == 403 && message.toLowerCase().contains('pro plan'));
  bool get isReceiptConflict =>
      code == 'RECEIPT_BELONGS_TO_OTHER_ACCOUNT' || statusCode == 409;
  bool get isPurchasePending =>
      code == 'PURCHASE_PENDING' || statusCode == 202;

  @override
  String toString() =>
      message.isNotEmpty ? message : 'Server error occurred ($statusCode).';
}
