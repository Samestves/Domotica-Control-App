/// Versión que se muestra en la app. Mantener igual a `version` en pubspec.yaml.
const appVersion = 'Alpha 0.9.12';
const appBuild = 32;

/// Qué trae esta versión. La app lo muestra una vez al abrirla después de actualizar (y en Ajustes → Acerca de),
/// y tool/publicar.ps1 lo usa como descripción de la Release en GitHub. Una frase corta por punto.
const appNews = [
  'Manejar el robot con la voz: «adelante», «atrás», «gira a la derecha», «gira a la izquierda» y «para» (con carro-0.8).',
  'Cada orden es un paso medido que termina solo: «adelante 20» avanza 20 cm. También «baja el lápiz» y «escribe hola».',
  'Los ojos del robot: de cabeza y sin letras, solo los ojos. Se cambia en Ajustes del robot (con carro-0.8).',
  'Arreglos: ya no sale «No entiendo -> ERR…» al conectar el robot, y sus tarjetas no cortan el nombre en teléfonos angostos.',
  'Arreglo: el micrófono se abre aunque el teléfono no tenga voz para hablar.',
];
