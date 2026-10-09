"""Errors for projection and publication."""


class RecordProjectionError(ValueError):
    """Canonical engine output cannot be projected into a valid record."""


class PublicationError(RuntimeError):
    """Publication failed for a non-conflict reason."""


class PublicationValidationError(PublicationError, ValueError):
    """Input bundle or destination failed validation before any write."""


class PublicationConflictError(PublicationError):
    """Existing durable record conflicts with the projected document."""
