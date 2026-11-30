/// Versión que se muestra en la app. Mantener igual a `version` en pubspec.yaml.
const appVersion = 'Alpha 0.9.14';
const appBuild = 34;

/// Qué trae esta versión. La app lo muestra una vez al abrirla después de actualizar (y en Ajustes → Acerca de),
/// y tool/publicar.ps1 lo usa como descripción de la Release en GitHub. Una frase corta por punto.
const appNews = [
  'Con casa-1.2 la alarma suena a los 5 segundos de abrirse el garaje o la puerta principal (antes 20). La tarjeta de seguridad ya no dice «20 s».',
  'La casa de demostración también avisa a los 5 segundos.',
  'Trae todo lo de la 0.9.13: calibrar el robot paso a paso y el arreglo de «para» con el acelerador.',
];
