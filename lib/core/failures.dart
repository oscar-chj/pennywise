import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Every failure a repository can throw. §7.11 decides the action per kind:
/// [OfflineFailure] and [ServerFailure] are retried, everything else is shown.
sealed class RepositoryFailure implements Exception {
  const RepositoryFailure(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => '${runtimeType.toString()}: $message';
}

final class ValidationFailure extends RepositoryFailure {
  const ValidationFailure(super.message, [super.cause]);
}

final class AuthFailure extends RepositoryFailure {
  const AuthFailure(super.message, [super.cause]);
}

final class ForbiddenFailure extends RepositoryFailure {
  const ForbiddenFailure(super.message, [super.cause]);
}

final class ConflictFailure extends RepositoryFailure {
  const ConflictFailure(super.message, [super.cause]);
}

final class NotFoundFailure extends RepositoryFailure {
  const NotFoundFailure(super.message, [super.cause]);
}

final class OfflineFailure extends RepositoryFailure {
  const OfflineFailure(super.message, [super.cause]);
}

final class ServerFailure extends RepositoryFailure {
  const ServerFailure(super.message, [super.cause]);
}

final class UnexpectedFailure extends RepositoryFailure {
  const UnexpectedFailure(super.message, [super.cause]);
}

/// The only place SDK exceptions become repository failures.
RepositoryFailure mapException(Object error) {
  if (error is RepositoryFailure) return error;

  if (error is PostgrestException) {
    final message = error.message;
    switch (error.code) {
      case '23505':
        return ConflictFailure(message, error);
      case '42501':
        return ForbiddenFailure(message, error);
      case '23502':
      case '23503':
      case '23514':
      case '22023':
      case '22P02':
        return ValidationFailure(message, error);
      case 'P0002':
        return NotFoundFailure(message, error);
      case '28000':
      case 'PGRST301':
      case 'PGRST302':
        return AuthFailure(message, error);
    }
    return ServerFailure(message, error);
  }

  if (error is FunctionException) {
    if (error.status == 401) {
      return AuthFailure(error.details.toString(), error);
    }
    if (error.status == 403) {
      return ForbiddenFailure(error.details.toString(), error);
    }
    if (error.status == 404) {
      return NotFoundFailure(error.details.toString(), error);
    }
    if (error.status == 400) {
      return ValidationFailure(error.details.toString(), error);
    }
    return ServerFailure(error.details.toString(), error);
  }

  if (error is AuthException) {
    if (error.statusCode == '400' || error.statusCode == '422') {
      return ValidationFailure(error.message, error);
    }
    return AuthFailure(error.message, error);
  }

  if (error is StorageException) {
    if (error.statusCode == '404') return NotFoundFailure(error.message, error);
    if (error.statusCode == '403') {
      return ForbiddenFailure(error.message, error);
    }
    return ServerFailure(error.message, error);
  }

  if (error is SocketException ||
      error is TimeoutException ||
      error is HttpException) {
    return OfflineFailure(error.toString(), error);
  }

  if (error is FormatException) return ValidationFailure(error.message, error);

  return UnexpectedFailure(error.toString(), error);
}
