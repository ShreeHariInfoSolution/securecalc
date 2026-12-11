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

  ApiException({
    required this.statusCode,
    required this.message,
  });

  bool get isUnauthorized => statusCode == 401;
  bool get isConflict => statusCode == 409;
  bool get isRateLimited => statusCode == 429;

  @override
  String toString() =>
      message.isNotEmpty ? message : 'Server error occurred ($statusCode).';
}
