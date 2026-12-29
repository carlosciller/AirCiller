import Foundation

enum AirCillerError: LocalizedError {
    case ffmpegMissing
    case ffprobeMissing
    case probeFailed(String)
    case noVideo
    case ffmpegStopped(String)
    case unsupportedSubtitle(String)
    case subtitlePreparationFailed(String)
    case invalidVODPackage(String)
    case noMediaRequest

    var errorDescription: String? {
        switch self {
        case .ffmpegMissing:
            return L10n.text(
                "La instalación de AirCiller está incompleta: falta FFmpeg. Vuelve a descargar e instalar AirCiller."
            )
        case .ffprobeMissing:
            return L10n.text(
                "La instalación de AirCiller está incompleta: falta ffprobe. Vuelve a descargar e instalar AirCiller."
            )
        case .probeFailed(let message):
            return message.isEmpty
                ? L10n.text("No se pudo leer el archivo. Comprueba que esté disponible y vuelve a intentarlo.")
                : message
        case .noVideo:
            return L10n.text("El archivo no contiene ninguna pista de vídeo.")
        case .ffmpegStopped(let message):
            return message.isEmpty
                ? L10n.text("El motor se detuvo antes de completar la película.")
                : L10n.format("El motor se detuvo: %@", message)
        case .unsupportedSubtitle(let message):
            return L10n.text(message)
        case .subtitlePreparationFailed(let message):
            return L10n.format("No se pudieron preparar los subtítulos: %@", L10n.text(message))
        case .invalidVODPackage(let message):
            return L10n.format(
                "La película preparada no superó la comprobación: %@",
                L10n.text(message)
            )
        case .noMediaRequest:
            return L10n.text(
                "AirCiller no recibió ninguna solicitud de vídeo. Comprueba que el destino sigue conectado y pulsa Reproducir para reintentarlo."
            )
        }
    }
}
