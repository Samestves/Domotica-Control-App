/// Versión que se muestra en la app. Mantener igual a `version` en pubspec.yaml.
const appVersion = 'Alpha 0.9.16';
const appBuild = 36;

/// Qué trae esta versión. La app lo muestra una vez al abrirla después de actualizar (y en Ajustes → Acerca de),
/// y tool/publicar.ps1 lo usa como descripción de la Release en GitHub. Una frase corta por punto.
const appNews = [
  'Diseño más limpio: textos como se escriben (sin MAYÚSCULAS espaciadas), tarjetas sin bordes y el estado con un punto de color.',
  'Agregar dispositivo busca solo por Bluetooth y Wi-Fi: muestra la casa o el robot que encontró y lo conecta con un toque.',
  'Sin internet la voz ya no se traba: prueba otro español, explica qué pasa y deja descargar el español o escribir la orden.',
  'Se quitó la opción Arduino + HM-10, que nadie usaba.',
];
