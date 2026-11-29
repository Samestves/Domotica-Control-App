/// Versión que se muestra en la app. Mantener igual a `version` en pubspec.yaml.
const appVersion = 'Alpha 0.9.13';
const appBuild = 33;

/// Qué trae esta versión. La app lo muestra una vez al abrirla después de actualizar (y en Ajustes → Acerca de),
/// y tool/publicar.ps1 lo usa como descripción de la Release en GitHub. Una frase corta por punto.
const appNews = [
  'Calibrar el robot paso a paso (Ajustes del robot): que avance hacia adelante, gire hacia el lado pedido, vaya derecho, dé la vuelta justa y el marcador toque el papel.',
  'Con carro-0.9 el robot tiene más fuerza (pierde menos pasos: va más derecho y las letras salen mejor) y anda más rápido.',
  'Con carro-0.9 se corrige el recto si una rueda avanza más que la otra, y el marcador espera a apoyarse antes de trazar.',
  'Arreglo: «para» por voz ya no deja puesto el acelerador (antes el robot volvía a andar solo).',
];
