import '../data/ai/errors.dart';
import 'x.dart';

String describeProbeInFlightL10n() => L10n.current.aiErrProbeInFlight;

String describeErrorL10n(AiError error) {
  final strings = L10n.current;
  if (error.isHtml) return strings.aiErrHtml(error.status);
  return switch (error.kind) {
    AiErrorKind.auth => strings.errorAuth,
    AiErrorKind.badRequest => strings.aiErrBadRequest,
    AiErrorKind.notFound => strings.aiErrNotFound,
    AiErrorKind.quota => strings.errorQuota,
    AiErrorKind.rate => strings.errorRate,
    AiErrorKind.contextOverflow => strings.errorContextOverflow,
    AiErrorKind.server => strings.errorServer,
    AiErrorKind.network => strings.errorNetwork,
    AiErrorKind.timeout => strings.aiErrTimeout,
    AiErrorKind.aborted => strings.errorAborted,
    AiErrorKind.empty => strings.errorEmpty,
    AiErrorKind.unknown => strings.errorUnknown,
  };
}
