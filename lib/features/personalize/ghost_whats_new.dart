import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../services/phone_export/phone_music_exporter.dart';
import '../sound/ghost_sound.dart';
import 'ghost_personalize_page.dart';

/// Una versión con sus mejoras y bugs arreglados.
class GhostRelease {
  const GhostRelease({
    required this.version,
    required this.date,
    required this.improvements,
    required this.fixes,
    this.intro,
  });

  /// Unas palabras antes de la lista (opcional).
  final String? intro;

  final String version;
  final String date;
  final List<String> improvements;
  final List<String> fixes;
}

/// Historial de cambios. La primera es la versión actual: al subir la versión
/// en AppConstants.appVersion se agrega una entrada nueva arriba.
const List<GhostRelease> ghostReleases = <GhostRelease>[
  GhostRelease(
    version: '1.8.2',
    date: '1 ene 2027',
    intro: 'Llegó Spike 🐶 y el nuevo reproductor Nube ✨',
    improvements: <String>[
      'Nueva mascota: Spike, con 6 poses de baile en la barra, Inicio, '
          'corazones, tarjetas para compartir y el Vinilo clásico.',
      'Widgets de Spike (normal y consolita) para Android y iPhone, que '
          'bailan mientras suena tu música y cambian de color al tocarlos.',
      'Rediseñamos Nube por completo: portada flotante en cristal líquido, '
          'cielo vivo con aurora boreal, estrellas, arco celestial y luna '
          'creciente real.',
      'Inicio ahora dice GhostMusic con tu mascota a la par. Tocala, a ver '
          'qué hace.',
    ],
    fixes: <String>[
      'En iPhone ya podés cambiar la salida de audio desde el reproductor: '
          'AirPods, parlantes, AirPlay, lo que tengás a mano.',
    ],
  ),
  GhostRelease(
    version: '1.8.1',
    date: '31 dic 2026',
    intro: 'Feliz año 🎆 Las mascotas se soltaron 👻🐱💀',
    improvements: <String>[
      'Dale corazón a una canción y mirá lo que hace tu mascota. Después '
          'quitáselo... pobre corazón 💔',
      'La barra del reproductor ahora son puras barritas subiendo y bajando, '
          'y la mascota va en medio.',
      'Si dejás el video solo en la pantalla, ella se queda abajo bailando.',
      'También sale cuando compartís una canción, a la par de GhostMusic.',
      'En ¿Qué está sonando? se pone a bailar mientras busca la canción '
          '(iPhone).',
      'A la consolita ya le podés cambiar el color: tocá la paleta, o a la '
          'mascota (iPhone).',
      'En Oscuro, el fondo agarra el color que escojás.',
    ],
    fixes: <String>[
      'Con "Mi tema" prendido, escoger Claro, Oscuro o un color no hacía '
          'nada. Ya jala, y Claro ahora sí es blanco.',
    ],
  ),
  GhostRelease(
    version: '1.8.0',
    date: '31 dic 2026',
    intro: 'Calaverita, consolita y Ajustes más ordenado 👻🐱💀',
    improvements: <String>[
      'Ajustes quedó mucho más corto. El Audio Lab ahora se llama GhostLab y '
          'ahí está todo lo del sonido: calidad, temporizador para dormir y '
          'saltar silencios.',
      'El reproductor, su estudio y las letras se mudaron a Apariencia. Las '
          'descargas, el Recap, tus dispositivos y la tele están en General.',
      'En iPhone, el fantasmita y el gatito de los widgets bailan en las '
          'partes movidas y se mecen en las tranquilas.',
      'Llegó la calaverita 💀 con su propio widget. Mueve los ojos y canta '
          'con tu música.',
      'La consolita: un widget como los juegos de antes, con la hora y tu '
          'canción. A es play, B es la siguiente y con la cruz vas para '
          'los lados. Hay una para cada personaje.',
      'También podés cambiar el ícono de la app en tu iPhone. Hay nueve '
          'nuevos, y están en Apariencia.',
      'El fantasmita, el gatito y la calaverita ya caben en la pantalla de '
          'bloqueo del iPhone, chiquitos y con el nombre de la canción. Si '
          'los tocás, ponen o pausan la música.',
      'Con las portadas animadas de Apple Music prendidas, si una canción no '
          'tiene animada, su carátula llena toda la pantalla y se refleja '
          'abajo como en un espejo.',
      'Ahí los botones ya no se van solos: tocá la pantalla para esconderlos '
          'y tocá otra vez para que vuelvan. Con video sigue igual, se '
          'quitan a los 5 segundos.',
      'El fantasmita, el gatito o la calaverita ahora bailan en la barra del '
          'reproductor, con sus barritas siguiéndolos. Elegís uno distinto '
          'para cada reproductor en Apariencia (Constelación no lleva).',
      'En el Vinilo es lo más bonito: cuando cambia la canción, el fantasmita '
          'o el gatito sale de la barra, se lleva el disco, trae el nuevo y '
          'se regresa a bailar.',
    ],
    fixes: <String>[
      'Si estabas en Apariencia (o en cualquier parte de Ajustes) y abrías el '
          'reproductor, al cerrarlo te mandaba al principio. Ya volvés a donde '
          'estabas.',
      'Al cerrar la app con música, los widgets del iPhone seguían '
          'moviéndose como si nada. Ya se detienen.',
    ],
  ),
  GhostRelease(
    version: '1.7.9',
    date: '31 dic 2026',
    intro: 'El fantasmita ya tiene compañía 👻🐱 (iPhone)',
    improvements: <String>[
      'Llegó el gatito: un widget nuevo con sus audífonos, su música y sus '
          'barritas. Cuando pausás, se duerme.',
      'El gatito y el fantasmita vienen en tres tamaños: cuadrito, mediano y '
          'grande. El cuadrito es nuevo para los dos.',
      'Tocá a cualquiera y cambia su fondo. Cada uno guarda su propio color.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.7.8',
    date: '30 dic 2026',
    intro: 'El fantasmita agarró ritmo 👻🎶 (iPhone)',
    improvements: <String>[
      'Las barritas del widget del fantasmita ya se mueven mientras suena la '
          'música. Si la canción está guardada en el teléfono, suben y bajan '
          'con lo que de verdad lleva en esa parte.',
    ],
    fixes: <String>[
      'En ese mismo widget, el nombre de la canción y el botón de pausa salían '
          'dobles, como con sombra.',
    ],
  ),
  GhostRelease(
    version: '1.7.7',
    date: '30 dic 2026',
    intro: '¿Cómo se llama esa canción? Ahora GhostMusic te dice 👻 (iPhone)',
    improvements: <String>[
      '¿Qué está sonando? Tocalo en Buscar, dejá que escuche unos segundos y '
          'te dice qué canción es. Le das play ahí mismo o la mandás a '
          'Favoritos, y te queda guardada la lista de las que encontró.',
      'También hay un botón para el Centro de Control y se lo podés pedir a '
          'Siri: "qué está sonando en GhostMusic".',
      'Widget nuevo del fantasmita pixelado, mediano y grande. Tocá al '
          'fantasmita y cambia el fondo: blanco, verde, negro, rojo, azul o '
          'rosado.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.7.6',
    date: '29 dic 2026',
    intro: 'GhostMusic se salió de la app 👻 (iPhone)',
    improvements: <String>[
      'Llegaron los widgets: lo que suena con su portada y lo que sigue, tus '
          'playlists a un toque y uno para la playlist que vos elijás. '
          'También hay para la pantalla de bloqueo.',
      'La letra va en vivo en la pantalla de bloqueo y en la isla dinámica, '
          'con botones para pausar, saltar y darle me gusta.',
      'Podés poner botones de GhostMusic en el Centro de Control y en el '
          'botón de Acción.',
      'Siri aprendió más: "me gusta esta canción", "agregala a mi playlist" o '
          '"ponela después".',
    ],
    fixes: <String>[
      'Si tu música es local, su portada también sale en los widgets.',
    ],
  ),
  GhostRelease(
    version: '1.7.5',
    date: '29 dic 2026',
    intro: 'Siri ya le entiende a GhostMusic 🎙️',
    improvements: <String>[
      'Con el Siri nuevo de iOS 27 podés pedir "pon Lady Gaga en GhostMusic", '
          '"pon mis favoritos en GhostMusic" o la canción que se te ocurra.',
    ],
    fixes: <String>[
      'Siri decía que GhostMusic no aceptaba pedidos de música.',
    ],
  ),
  GhostRelease(
    version: '1.7.4',
    date: '29 dic 2026',
    intro: 'Ahora le podés pedir música a Siri 🎙️',
    improvements: <String>[
      'En iPhone decile: "Oye Siri, pon mis favoritos en GhostMusic", o el '
          'nombre de una playlist, un artista o una canción que tengás en '
          'Favoritos.',
      'Si querés otra cosa, decile "pon música en GhostMusic" y te pregunta '
          'qué querés escuchar.',
    ],
    fixes: <String>[
      'Dejamos lista la app de iPhone para llegar por TestFlight.',
    ],
  ),
  GhostRelease(
    version: '1.7.3',
    date: '25 dic 2026',
    intro: 'El video ya no suena doble 🎬',
    improvements: <String>[
      'Si bajás el Centro de Control o las notificaciones, el video sigue '
          'tranquilo, sin cortes.',
    ],
    fixes: <String>[
      'En iPhone, con el video puesto se oía la canción dos veces, como con '
          'eco. Ahora solo suena el video.',
      'En iPhone, al actualizar la app ya no se le olvida dónde está tu '
          'música descargada.',
    ],
  ),
  GhostRelease(
    version: '1.7.1',
    date: '25 dic 2026',
    intro: 'Cambio de look en el celular y en Linux ✨',
    improvements: <String>[
      'Con la apariencia GhostMusic, la Biblioteca es otra: tus fijadas '
          'arriba, todo ordenado en filas y abajo lo que agregaste hace poco.',
      'Radio ya tiene su botón abajo, y tu música local ahora vive dentro de '
          'la Biblioteca.',
      'Inicio, Buscar, los álbumes, los artistas y las letras también se '
          'pusieron guapos.',
      'Para cantar, le bajás la voz a la canción con el dedo, de arriba para '
          'abajo.',
      'Entrás a un artista y te sale si viene de gira, primero en tu país.',
    ],
    fixes: <String>[
      'Lo que agregás a la cola ya no se borra: suena apenas termina la '
          'canción que estás escuchando.',
      'Si una canción está en Favoritos y también en tus archivos, sale una '
          'sola vez y suena la de mejor calidad.',
      'El botón de buscar ahora es una lupa y ya.',
    ],
  ),
  GhostRelease(
    version: '1.7.0',
    date: '25 dic 2026',
    intro: 'Pantalla completa sin interrupciones 🎬',
    improvements: <String>[
      'Podés dejar los videos corriendo en pantalla completa: termina uno y '
          'entra el que sigue solito.',
    ],
    fixes: <String>[
      'En pantalla completa, al terminar un video volvía a empezar el mismo '
          'aunque ya sonara la otra canción.',
      'La barra del video se queda donde la soltás, ya no se regresa al '
          'inicio.',
    ],
  ),
  GhostRelease(
    version: '1.6.99',
    date: '25 dic 2026',
    intro: 'Tu biblioteca, ahora sí completa 📚',
    improvements: <String>[
      'En PC el buscador del menú es más grande y cómodo.',
      'La franja de arriba de la ventana quedó limpia, sin el nombre ni el '
          'iconito, y del mismo color que la app.',
    ],
    fixes: <String>[
      'En PC, Canciones, Artistas y las agregadas hace poco salían vacías si '
          'no tenías nada descargado. Ahora sale lo de tus Me gusta y tus '
          'playlists, aunque lo escuchés por internet.',
    ],
  ),
  GhostRelease(
    version: '1.6.98',
    date: '25 dic 2026',
    intro: 'La compu se estrena diseño 🎁',
    improvements: <String>[
      'En PC, con la apariencia GhostMusic, todo cambió de lugar: el menú y '
          'tus playlists a la izquierda, el reproductor arriba y tu música en '
          'grande en el resto.',
      'Tocás una canción y suena sin sacarte de donde estabas. Si querés el '
          'reproductor grande, le das clic a la carátula de arriba.',
      'La cola se abre a la derecha y te deja seguir navegando.',
    ],
    fixes: <String>[
      'En PC, abrir un álbum o un artista ya no tapa el reproductor.',
    ],
  ),
  GhostRelease(
    version: '1.6.97',
    date: '24 dic 2026',
    intro: 'Un solo sonido a la vez 🙌',
    improvements: <String>[
      'Si el video trae una intro que la canción no tiene, ahora se la salta: '
          'cuando te pasás al video entra en la misma parte que venías '
          'cantando.',
    ],
    fixes: <String>[
      'A veces, al pasarte al video, sonaban la canción y el video '
          'encimados. Ya no: cuando suena el video, la canción se queda '
          'calladita por detrás.',
    ],
  ),
  GhostRelease(
    version: '1.6.96',
    date: '24 dic 2026',
    intro: 'Ahora sí, el video suena a video 🎬',
    improvements: <String>[
      'En modo Video ahora suena el audio del propio video, como en Spotify, '
          'y sigue en el segundo donde ibas. Mientras el video carga seguís '
          'oyendo la canción, así no te quedás en silencio. Y al volver a '
          'Música, la canción sigue donde iba el video.',
      'En PC con Windows hay un mini reproductor: un cuadrito que se queda '
          'encima de todo, aunque estés en WhatsApp. Lo movés donde querás, le '
          'cambiás el tamaño, y ahí mismo pasás de la canción al video.',
    ],
    fixes: <String>[
      'El video ya no va adelantado ni atrasado con lo que oís: el sonido y '
          'la imagen son del mismo video.',
      'En PC el video ya no se congela cuando te pasás a otra ventana.',
    ],
  ),
  GhostRelease(
    version: '1.6.95',
    date: '24 dic 2026',
    intro: 'Seguís justo donde te quedaste 🎶',
    improvements: <String>[
      'El buscador quedó limpio, al estilo Apple Music: barrita gris '
          'redondeada, título grande, filtros en pastillitas delgadas y, en '
          'vez de los cuadros de categorías, tus búsquedas recientes.',
      'Ahora podés buscar dentro de tu Biblioteca: escribís y te salen tus '
          'canciones, álbumes y artistas en una lista.',
      'Mientras una canción suena, la app la va guardando completa. Si se te '
          'va la señal a medio camino, sigue sonando desde lo guardado, en el '
          'mismo segundo.',
      'El FLAC llega más rápido: si una fuente se tarda, la app agarra la '
          'otra que ya encontró la canción, sin quedarse esperando.',
      'Ya podés tener varias cuentas de YouTube Music: agregás otra desde '
          'tu cuenta y cambiás entre ellas con un toque, sin volver a entrar.',
      'En Android hay dos widgets nuevos: Mini, un cuadradito con la portada '
          'y play, y Ancho, con la portada grande, el nombre y los controles.',
      'Llegó Mi tema: escogés tus colores y tu fondo, armás tu Inicio como '
          'querás (quitás la portada grande, apagás secciones o les cambiás '
          'el orden) y lo compartís con tus amigos con un código o un QR.',
    ],
    fixes: <String>[
      'Si cerrabas la app o apagabas el teléfono, la canción se acordaba del '
          'segundo donde ibas, pero al darle play arrancaba desde el inicio. '
          'Ya no: ahora sigue justo donde te quedaste.',
      'En Android, el DAC USB solo funcionaba la primera vez que lo '
          'conectabas. Ahora, si lo desconectás y lo volvés a conectar, la '
          'app lo vuelve a agarrar sin reiniciar el teléfono.',
      'Tu música local salía repetida (hasta tres o cuatro veces la misma). '
          'Ahora cada canción sale una sola vez, y ya no se cuentan los '
          'archivos que están en la papelera de Archivos.',
      'En iPhone volvió la opción de guardar también una copia de tus '
          'canciones en Música, por si la querés.',
    ],
  ),
  GhostRelease(
    version: '1.6.94',
    date: '21 dic 2026',
    intro: 'Tus descargas, otra vez en su lugar 🎧',
    improvements: <String>[
      'En iPhone ahora todo queda en una sola carpeta, GhostMusic-Music: '
          'las canciones en audio y las portadas en thumbnails. Ya no se '
          'hace la copia aparte en Música.',
    ],
    fixes: <String>[
      'Si borrabas la carpeta de música y la recuperabas, tus canciones de '
          'Favoritos salían como no descargadas y sonaban por internet. Ahora '
          'la app las vuelve a encontrar solita al abrirse, les pone su '
          'chequecito y suenan desde el archivo, en su calidad de siempre.',
      'Si una canción está repetida en la carpeta, sale una sola vez y suena '
          'la de mejor calidad.',
      'Si la carpeta desaparece un ratito, la app ya no se olvida de tus '
          'descargas.',
    ],
  ),
  GhostRelease(
    version: '1.6.93',
    date: '19 dic 2026',
    intro: 'Arreglitos para cantar a gusto 🎤',
    improvements: <String>[
      'Si tenés la música en pausa, la app ya no se pone a preparar la '
          'siguiente canción por su cuenta. Lo hace apenas le das play, así '
          'te ahorrás datos y batería.',
    ],
    fixes: <String>[
      'En Android, cuando le dabas a grabar en el karaoke con cámara, a '
          'veces la canción se brincaba a la siguiente. Ya no: ahora graba '
          'desde donde va la canción, sin regresarla ni adelantarla, igual '
          'que en iPhone.',
    ],
  ),
  GhostRelease(
    version: '1.6.92',
    date: '16 dic 2026',
    intro: '¡Ahora sí, a cantar! 🎤',
    improvements: <String>[
      'Abrí la letra de cualquier canción y vas a ver un micrófono a la par '
          'de traducir. Le das y la voz se va, para que la cantés vos. Si te '
          'perdés, mové la barrita y te deja un poquito de voz de fondo.',
      'Y sale también una camarita: te grabás cantando con la letra pasando '
          'abajo, le ponés eco o efecto de estadio si querés, y lo guardás o se '
          'lo mandás a quien quieras. En Android la canción arranca desde el '
          'principio cuando le das a grabar.',
      '¿Querés tus canciones bajadas en otro reproductor? En el Audio Lab ya '
          'podés bajarlas en M4A y te llegan con su portada y su letra. Las '
          'de HiFi también.',
      'Si andás con datos, podés ponerle una calidad más baja para que no se '
          'te vaya el saldo. En Wi-Fi sigue igual.',
    ],
    fixes: <String>[
      'El karaoke ya no se oye raro ni distorsionado: ahora quita solo la '
          'voz y deja el bajo, la batería y el estéreo como estaban.',
      'Si salís de la letra, el karaoke se apaga solito. Ya no te quedás sin '
          'voz sin saber por qué.',
      'En iPhone ahora dice AAC donde antes decía Opus, que es lo que de '
          'verdad suena. El Opus te llega cuando descargás.',
    ],
  ),
  GhostRelease(
    version: '1.6.91',
    date: '15 dic 2026',
    intro: 'Arreglos para que todo vuelva a sonar 🔧',
    improvements: <String>[
      'Las descargas vuelven a bajar de 3 en 3, como antes, que era más '
          'estable.',
    ],
    fixes: <String>[
      'Después de cambiar entre Opus y HiFi, a veces la música se quedaba en '
          'silencio y ninguna canción volvía a sonar. Ya no pasa.',
      'Las canciones del catálogo HiFi que no aparecen en YouTube vuelven a '
          'sonar como antes.',
      'En el Audio Lab, "Modo y calidad de audio" ya se puede deslizar: con '
          'las opciones nuevas no cabía y se quedaba trabado.',
    ],
  ),
  GhostRelease(
    version: '1.6.90',
    date: '15 dic 2026',
    intro: 'Volumen parejo 🎚️',
    improvements: <String>[
      'Nuevo en el Audio Lab: "Volumen parejo". Si lo prendés, las canciones '
          'que vienen grabadas muy fuertes se bajan solas, así ya no tenés que '
          'andar moviéndole al volumen entre una y otra (como "Normalizar '
          'volumen" de Spotify). Funciona en iPhone y Android con las '
          'canciones en Opus.',
    ],
    fixes: <String>[
      'En Android, al cambiar de canción a veces se quedaba el volumen de la '
          'anterior.',
    ],
  ),
  GhostRelease(
    version: '1.6.89',
    date: '15 dic 2026',
    intro: 'Efecto vidrio ✨',
    improvements: <String>[
      'Nueva opción en Ajustes › Reproductor: "Efecto vidrio en las '
          'canciones". Las canciones de las listas se ven como vidrio '
          'transparente con un brillito, sin que la app se ponga pesada.',
      'Los botones de la cola de reproducción ahora son píldoras más finas, '
          'como en Apple Music.',
    ],
    fixes: <String>[
      'Ajustes menores de diseño.',
    ],
  ),
  GhostRelease(
    version: '1.6.88',
    date: '15 dic 2026',
    intro: 'El modo video, mejorado 🎬',
    improvements: <String>[
      'Candado en el video: lo bloqueás y ya no se pausa ni se adelanta si lo '
          'tocás sin querer (ideal en el carro o en la bolsa). Tocás y sale el '
          'botón para desbloquear.',
      'Chip de velocidad en el video: tocalo para ir entre 0.75x, 1x, 1.25x, '
          '1.5x y 2x.',
      'Marcas de SponsorBlock en la barra del video: ves de colores las '
          'partes que no son la canción (intros, patrocinios, partes sin '
          'música).',
    ],
    fixes: <String>[
      'Ajustes menores en el modo video.',
    ],
  ),
  GhostRelease(
    version: '1.6.87',
    date: '15 dic 2026',
    intro: 'Inicio renovado 🏠',
    improvements: <String>[
      'Arriba de Inicio ahora está "Volver a escuchar": una cuadrícula con '
          'las portadas de lo último que escuchaste, para ponerlo de un toque.',
      'Chips de categorías hasta arriba (Relax, Fiesta, Entrenar…) para '
          'brincar directo a lo que andás buscando.',
      '"Encuentra tu mood" sale en otro orden cada vez que abrís la app.',
      'Jalá Inicio hacia abajo para refrescar las recomendaciones.',
    ],
    fixes: <String>[
      'En "Recientes" ya no se repite la misma canción varias veces.',
    ],
  ),
  GhostRelease(
    version: '1.6.86',
    date: '15 dic 2026',
    intro: 'Elegí en qué equipo suena 🔊',
    improvements: <String>[
      'Nuevo: Mis dispositivos. Uní tu iPhone, tu PC y tu Android con un '
          'código y elegí en cuál suena la música, aunque no estén en el mismo '
          'Wi-Fi. Con "Mandar" lo que suena se pasa al otro equipo en el mismo '
          'segundo (y aquí se pausa); con "Traer" te jalás lo que suena allá.',
      'Lo encontrás en Ajustes › Mis dispositivos y con el botón de bocinas '
          'en la cola de reproducción.',
    ],
    fixes: <String>[
      'Ajustes menores para que todo vaya más fluido.',
    ],
  ),
  GhostRelease(
    version: '1.6.85',
    date: '15 dic 2026',
    intro: 'Que no se quede ninguna canción sin sonar 🔊',
    improvements: <String>[
      'Nueva opción en Ajustes › Reproductor: ocultar la rayita de arriba del '
          'reproductor. Igual lo podés cerrar deslizando hacia abajo.',
    ],
    fixes: <String>[
      'Con HiFi prendido, las canciones que salían de la búsqueda HiFi y no '
          'tenían FLAC se quedaban sin sonar en vez de pasarse a Opus. Ahora '
          'la app las busca mejor para tocarlas en Opus (prueba dos veces, y '
          'también solo con el nombre de la canción).',
    ],
  ),
  GhostRelease(
    version: '1.6.84',
    date: '15 dic 2026',
    intro: 'Sabé cuáles fuentes de verdad te dan FLAC 🔎',
    improvements: <String>[
      'En Audio Lab › Fuentes de audio hay un botón nuevo: "Probar cuáles '
          'dan FLAC de verdad". Le pide una canción a cada fuente y te dice '
          'si te da FLAC (con los bits y kHz), si solo da calidad normal o si '
          'no dio nada. Así sabés cuáles dejar arriba y cuáles apagar.',
    ],
    fixes: <String>[
      'Monochrome salía "Funciona" aunque ya no diera el FLAC, porque solo se '
          'revisaba la búsqueda. Ahora la prueba revisa el audio de verdad.',
    ],
  ),
  GhostRelease(
    version: '1.6.83',
    date: '15 dic 2026',
    intro: 'El HiFi ya no te deja sin música 🎶',
    improvements: <String>[
      'Nuevo en el Audio Lab: "Esperar al HiFi". Escogés cuántos segundos '
          'esperar al FLAC (de 1 a 10, viene en 4). Si tarda más, la canción '
          'arranca de una vez en Opus y, cuando el FLAC llega, se pasa sola '
          'a HiFi con un fundido suave, sin que tengás que hacer nada.',
    ],
    fixes: <String>[
      'Con HiFi prendido, algunas canciones salían en AAC y no sonaban. '
          'Ahora, si el servidor no tiene el FLAC, la canción suena en Opus.',
      'La app vuelve a presentarse ante los servidores de música como antes: '
          'con el cambio de la versión pasada el HiFi podía dejar de salir.',
    ],
  ),
  GhostRelease(
    version: '1.6.82',
    date: '15 dic 2026',
    intro: 'Descargas que no se rinden y cambios de calidad suavecitos 💚',
    improvements: <String>[
      'Las descargas ahora bajan hasta 6 canciones a la vez.',
      'Si una canción falla, se vuelve a intentar sola (hasta 3 veces). Si '
          'una descarga se queda trabada, se corta y arranca de nuevo.',
      'Las que de plano no bajaron te quedan en una lista en el circulito de '
          'descargas, con un botón para reintentarlas todas juntas.',
      'Cuando cambiás entre Opus y HiFi en el Audio Lab, la canción que suena '
          'se pasa a la nueva calidad ahí mismo, con un fundido suave y en el '
          'mismo punto donde iba (en iPhone y Android).',
      'Ya podés prender y apagar AutoMix desde la cola de reproducción.',
      'Nueva opción en Ajustes › Reproductor: mantener la pantalla encendida '
          'con el reproductor abierto. Con la letra abierta ya no se apaga '
          'nunca, ahora también en iPhone.',
      'El HiFi / FLAC de GhostMusic viene de los servidores de Monochrome. '
          'Ahora la app se presenta con su propio nombre ante ellos, y en el '
          'Audio Lab hay un botón para apoyarlos. Una vez al día, si escuchás '
          'bastante en HiFi, te sale una tarjetita para echarles la mano.',
    ],
    fixes: <String>[
      'Las letras que traían signos raros como &amp; o &#39; ya se ven con '
          'su signo normal.',
    ],
  ),
  GhostRelease(
    version: '1.6.81',
    date: '13 dic 2026',
    intro: 'Adiós al silencio raro al empezar la mezcla 🎧',
    improvements: <String>[
      'Con "Igualar el ritmo" prendido, el ritmo de las dos canciones ahora '
          'se iguala de un solo paso y con muy pocos cambios.',
    ],
    fixes: <String>[
      'Al empezar una mezcla, la canción que se iba se callaba como un '
          'segundo y medio, como si se pausara sola. Era el cambio de ritmo '
          'del Modo DJ, que el iPhone no aguantaba tan seguido. Ya no se '
          'corta.',
    ],
  ),
  GhostRelease(
    version: '1.6.80',
    date: '13 dic 2026',
    intro: 'Arreglé la letra después de una mezcla 🎤',
    improvements: <String>[
      'La pantalla ya no se cambia a la canción nueva tan temprano: se '
          'cambia cuando la que se va ya casi no se oye, igual que en Apple '
          'Music.',
      'Automix ahora calcula dónde meter la siguiente según lo que dura la '
          'mezcla: la canción que se va termina de apagarse justo antes de '
          'que empiece a cantar la nueva, así no se enciman las voces.',
    ],
    fixes: <String>[
      'En el iPhone, cuando una canción descargada (sobre todo en FLAC) '
          'entraba a media canción en una mezcla, el reloj y la letra iban '
          'corridos un par de segundos del audio. Ya cae exacto.',
    ],
  ),
  GhostRelease(
    version: '1.6.79',
    date: '13 dic 2026',
    intro: 'El Modo DJ ahora mezcla como Apple Music 🎧',
    improvements: <String>[
      'En cuanto la canción nueva se oye más que la que se va, la pantalla, '
          'la portada y la letra ya pasan a la nueva, mientras la otra se '
          'termina de apagar por detrás. Antes te quedabas viendo la canción '
          'vieja mientras ya sonaba la nueva.',
      'El cambio de bajos entre las dos canciones va junto con el cruce de '
          'volumen y es más largo, así que ya no se siente un brinco de '
          'volumen a media mezcla.',
      'El brillo de la barra cuando dice "Mezclando" se ve más.',
    ],
    fixes: <String>[
      'La letra de la canción que entra en una mezcla ya va sincronizada '
          'desde que empieza a sonar.',
    ],
  ),
  GhostRelease(
    version: '1.6.78',
    date: '13 dic 2026',
    intro: 'Una pulidita al Modo DJ y al reproductor 🎧',
    improvements: <String>[
      'Cuando el DJ mezcla, la barra se ilumina y la cruza un destello, y '
          '"Mezclando" se queda unos segundos después del cambio, como en '
          'Apple Music.',
      'La portada y el fondo del reproductor se funden suave con la '
          'siguiente canción, ya no cambian de golpe.',
      'Debajo de la barra ahora sale la calidad exacta de lo que estás '
          'oyendo (por ejemplo FLAC · 16-bit/44.1 kHz u OPUS). Tocala y te '
          'sale toda la info, como antes.',
    ],
    fixes: <String>[
      'Después de una mezcla del DJ, la canción nueva se quedaba un poquito '
          'más lenta o más rápida y la letra se desfasaba. Ya queda a su '
          'velocidad normal.',
    ],
  ),
  GhostRelease(
    version: '1.6.77',
    date: '13 dic 2026',
    intro: '¡Hola! Esta vez vienen audiolibros y un montón de arreglos que '
        'ustedes mismos me reportaron. Gracias por eso 💜',
    improvements: <String>[
      'Ya hay audiolibros 📚 Los encontrás en Inicio, abajo de Podcasts, y '
          'en Radio y Podcasts. Son libros gratis de LibriVox y los podés '
          'buscar por nombre o por autor.',
      'El libro se acuerda de dónde te quedaste, así que lo retomás '
          'tranquilo. Lo podés guardar en tu Biblioteca, bajarlo para '
          'escucharlo sin internet o meter tus propios audiolibros (.m4b o '
          'MP3).',
      'Mientras escuchás un libro tenés para regresar 15 s, adelantar 30 s, '
          'cambiar la velocidad, poner temporizador para dormir y dejar '
          'marcadores.',
      'Ahora todo suena en Opus de entrada. Si querés HiFi / FLAC, lo '
          'activás en Audio Lab › Modo y calidad de audio, y podés elegirlo '
          'aparte para Wi-Fi y para datos (por ejemplo HiFi en la casa y Opus '
          'en la calle). Si una canción no está en HiFi, suena en Opus sin que '
          'hagás nada.',
      'Con HiFi activo, la canción se busca en todas tus fuentes de audio a '
          'la vez. Si un servidor está caído o lento, ya no te hace esperar: '
          'agarra el siguiente que la tenga.',
      'La calidad ahora sale debajo de la barra del reproductor: '
          '"HIFI/FLAC LOSSLESS" u "OPUS". En Inicio y Búsqueda ya no aparece, '
          'para que se vea más limpio; en Biblioteca sí la vas a ver.',
      'La portada grande de Inicio quedó a pantalla completa, de orilla a '
          'orilla y hasta arriba.',
      'Nuevo: Explorar 🔥 En Inicio hay una tarjeta que te lleva a lo nuevo, '
          'lo que está pegando en tu país y los géneros, todo en un solo '
          'lugar.',
      'En la página de cada artista ahora sale su biografía y botones a sus '
          'redes (Instagram, TikTok, X, YouTube, Spotify y su página).',
      'Más letras: si no se encontraba la letra de una canción, ahora '
          'también se busca en NetEase (con tiempos) y en Genius. Los podés '
          'apagar en Ajustes, donde están los proveedores de letras.',
      'El Modo DJ ahora iguala el ritmo 🎧 Cuando mezcla, la canción que se '
          'va se pone al mismo ritmo que la que entra y los golpes caen '
          'juntos, sin cambiar el tono. Se nota más con canciones de ritmo '
          'parecido. Lo podés apagar en Audio Lab › Modo DJ › "Igualar el '
          'ritmo". (iPhone y Android)',
    ],
    fixes: <String>[
      'Iniciar sesión con Google ya funciona fuera de El Salvador 🌎 (a los '
          'de México y España no los dejaba).',
      'Si estás sin internet y la siguiente canción no está descargada, se '
          'salta a la próxima que sí tengas. Ya no se queda en pausa.',
      'Las canciones que bajaste en Opus suenan al toque, y "Descargar '
          'todas" ya no te las vuelve a bajar.',
      'El Modo DJ mezcla más parejo: la canción que entra ya no suena '
          'bajita ni se pausa al final, y también mezcla entre FLAC y Opus.',
      'En PC quité el fantasmita que flotaba encima de Inicio y el cuadro '
          'gris que salía en el aviso de "Sonando en tu iPhone".',
      'En el iPhone, las ventanas del Audio Lab (como Modo DJ) ya no tapan '
          'toda la pantalla y traen su botón para regresar.',
    ],
  ),
  GhostRelease(
    version: '1.6.76',
    date: '12 dic 2026',
    intro: 'Arreglo al compartir:',
    improvements: <String>[],
    fixes: <String>[
      'Compartir con sonido decía "No encontramos el audio de esta canción". '
          'Ahora prueba más caminos: el audio con el que suena la canción '
          '(aunque sea Opus), y en canciones de fuentes HiFi busca la misma '
          'en YouTube Music. Si aun así falla, el aviso dice el motivo.',
    ],
  ),
  GhostRelease(
    version: '1.6.75',
    date: '12 dic 2026',
    intro: 'Arreglo de descargas:',
    improvements: <String>[
      'Las canciones que agregaste desde una fuente HiFi (no desde YouTube) '
          'ahora se descargan igual: si la fuente HiFi no responde, la app '
          'busca la misma canción en YouTube Music y la baja de ahí.',
    ],
    fixes: <String>[
      'Algunas canciones no se descargaban con el error "Not a valid YouTube '
          'video" aunque sí sonaban.',
    ],
  ),
  GhostRelease(
    version: '1.6.74',
    date: '12 dic 2026',
    intro: 'Para encontrar por qué fallan algunas descargas:',
    improvements: <String>[
      'Cuando una descarga falla, ahora también dice el motivo real (lo que '
          'respondió YouTube o la fuente), no solo "No se pudo descargar".',
    ],
    fixes: <String>[
      'El error de las descargas escondía la causa verdadera.',
    ],
  ),
  GhostRelease(
    version: '1.6.73',
    date: '12 dic 2026',
    intro: 'Arreglos en las descargas:',
    improvements: <String>[
      'Si una descarga falla, tocala en la lista de Descargas para ver el '
          'error completo y copiarlo.',
    ],
    fixes: <String>[
      'Algunas canciones no se dejaban descargar (error de InnerTube) aunque '
          'sí sonaban. Ahora, si la descarga falla, la app prueba otra forma '
          'de bajarla: otra manera de pedir el audio a YouTube, en AAC si '
          'Opus no se pudo, y de YouTube si la fuente HiFi se cae a medio '
          'camino.',
      'El error de una descarga salía cortado y no se sabía qué pasó.',
      'En iPhone, compartir con video fallaba ("no pudo armar el video") en '
          'canciones descargadas en FLAC / Hi-Res. Ahora usa el audio de la '
          'canción que sí se puede poner en el video.',
    ],
  ),
  GhostRelease(
    version: '1.6.72',
    date: '12 dic 2026',
    intro: 'DJ nuevo, reproductor nuevo y letras a pantalla completa:',
    improvements: <String>[
      'Automix en el Modo DJ (Audio Lab → Modo DJ): la siguiente canción '
          'entra sin su intro, justo antes de que empiece a cantar, se pasan '
          'el bajo a la mitad y la que se va se aleja con un barrido. El '
          'cambio es más largo y se acomoda al ritmo.',
      'Mientras una canción se mezcla con la otra, el reproductor dice '
          '"Mezclando" (y en Ghost / Ghost 2 / Nube sale una pastilla con dos '
          'discos que se juntan).',
      'Reproductor nuevo "Nube": portada redonda con un anillo de onda que '
          'marca cuánto va la canción y late con el ritmo. La letra crece en '
          'la línea que se canta y se llena palabra por palabra.',
      'En Ghost, Ghost 2 y Nube, al abrir la letra los botones se esconden y '
          'la letra ocupa toda la pantalla. Tocá un espacio de la letra o '
          '"Controles" para verlos otra vez (se vuelven a esconder solos).',
    ],
    fixes: <String>[
      'Con la letra abierta, los botones ya no tapan la mitad de la letra.',
    ],
  ),
  GhostRelease(
    version: '1.6.71',
    date: '12 dic 2026',
    intro: 'Arreglos para la pantalla de bloqueo y para compartir:',
    improvements: <String>[
      'Al compartir con sonido ahora suena la canción que estás escuchando, '
          'desde la parte donde vas. Si le pusiste otro video de fondo, el '
          'video se queda de fondo pero ya no se cuela su audio.',
      'Si la canción está descargada o es de tu música local, se comparte '
          'directo del archivo, con la misma calidad que la escuchás.',
    ],
    fixes: <String>[
      'La pantalla de bloqueo del iPhone se quedaba sin portada en la música '
          'local. Ahora usa la que trae el archivo o, si no trae, la busca '
          'por internet.',
      'La tarjeta de compartir a veces salía sin portada (sobre todo en '
          'canciones descargadas). Ahora la busca bien y espera a que cargue '
          'antes de armar la imagen o el video.',
    ],
  ),
  GhostRelease(
    version: '1.6.70',
    date: '12 dic 2026',
    intro: 'Tu música local ya se siente parte de tu biblioteca:',
    improvements: <String>[
      'Cada canción en Local trae su corazón: tocalo y se va directo a '
          'Favoritos. Con los tres puntitos la agregás a cualquier playlist.',
      'También podés darle corazón en el reproductor cuando suena una '
          'canción local (antes ni salía el botón).',
      'Si una canción local no trae portada, la app le busca una por '
          'internet. Lo mismo con los álbumes.',
      'Dejá presionada cualquier playlist en Biblioteca (Favoritos también) '
          'para cambiarle la foto o fijarla arriba.',
    ],
    fixes: <String>[
      'La versión anterior no se armaba en iPhone ni en Linux por un error '
          'al elegir la foto de la playlist. Ya quedó.',
    ],
  ),
  GhostRelease(
    version: '1.6.69',
    date: '12 dic 2026',
    intro: 'Esta es de arreglos que me pidieron bastante:',
    improvements: <String>[
      'Ya podés meter tu música local a tus playlists y a Me gusta. En '
          'Local tocá los tres puntitos de la canción (o dejala presionada) '
          'y elegí "Agregar a Me gusta" o "Agregar a una playlist". El '
          'archivo no se copia ni se borra: solo se enlaza.',
      'La música local ahora muestra su portada en iPhone, PC y Linux (la '
          'que trae el archivo, o el cover.jpg / folder.jpg de la carpeta).',
      'Las playlists (y Me gusta) pueden tener tu propia foto: en el menú ⋯ '
          'de la playlist está "Cambiar foto".',
    ],
    fixes: <String>[
      'Cuando ponías una canción suelta y te salías de la app, al terminar '
          'se quedaba en silencio hasta que volvías a entrar. Ahora las '
          'canciones parecidas se buscan desde antes y sigue sonando sola.',
      'Si Monochrome pide su verificación (ya no deja entrar apps externas), '
          'la app lo salta un buen rato y pasa de una vez a la siguiente '
          'fuente, en vez de perder tiempo en cada canción.',
    ],
  ),
  GhostRelease(
    version: '1.6.68',
    date: '8 dic 2026',
    intro: 'Otra tanda, esta vez pensando en las letras y en entender mejor '
        'cómo suena cada canción:',
    improvements: <String>[
      'Traducción con el motor que querás: además de Google ahora está '
          'DeepL, ChatGPT, Gemini, Claude, Groq, DeepSeek, Mistral, '
          'OpenRouter, Ollama o tu propio servidor. Le ponés tu llave, elegís '
          'si la querés natural o literal y hasta le podés pedir algo, como '
          '"en español salvadoreño". Está en Letras › banderita del idioma › '
          'Motor de traducción.',
      'Las letras cargan más rápido: ahora se le pregunta a todos los '
          'proveedores al mismo tiempo, y si una canción no tiene letra, la '
          'app se acuerda por una semana y no la vuelve a buscar.',
      'Al tocar la etiqueta de calidad (FLAC, Opus…) ahora ves el camino '
          'del audio: de dónde viene, cómo se decodifica, si pasa por el '
          'ecualizador y a dónde sale.',
      'Si una canción suena en Opus en vez de FLAC, ahí mismo te dice por '
          'qué (no la tenía, tardó mucho, sin internet, pidió verificación…).',
      'Botón "Buscar en otra fuente": si salió mal o no sonó en FLAC, '
          'elegís otra fuente y cambia sin perder el punto donde ibas.',
      'iPhone: la letra que va sonando puede salir en la pantalla de '
          'bloqueo y en la isla dinámica. Se prende en Letras › opciones › '
          'Fuera de la app.',
    ],
    fixes: <String>[
      'Cuando una fuente HiFi fallaba no quedaba claro por qué; ahora en '
          'Fuentes de audio se marca si pidió verificación.',
    ],
  ),
  GhostRelease(
    version: '1.6.67',
    date: '8 dic 2026',
    intro:
        '¡Hola! Esta vez vienen varias cositas que me pidieron bastante. '
        'Aquí te cuento:',
    improvements: <String>[
      'Ahora podés cambiar de canción deslizando la portada: para la '
          'izquierda pasás a la siguiente y para la derecha regresás a la '
          'anterior. Funciona en todos los reproductores, también con el '
          'Canvas puesto, y en la PC con el mouse.',
      'La traducción de la letra se movió adonde tiene sentido: dentro de '
          'Letras, con el botoncito flotante de abajo. Y ya traduce en todos '
          'los reproductores, incluidos Ghost, Ghost 2 y Constelación.',
      'En la PC y en Linux la app ya se actualiza sola, igual que en '
          'Android: cuando salga una versión nueva te va a avisar, la baja y '
          'se vuelve a abrir ya actualizada.',
      'Al abrir esta versión te voy a preguntar cómo te gusta escuchar la '
          'música (HiFi / FLAC u Opus), para dejarla configurada a tu gusto. '
          'Lo cambiás cuando querás en el Audio Lab.',
      'iPhone: ya podés guardar tus descargas en el teléfono, igual que en '
          'Android. Se activa en Ajustes › Personalizar › Descargas en el '
          'teléfono y quedan en la app Archivos.',
    ],
    fixes: <String>[
      'Se quitó el botón de Traducir que salía en el reproductor y en el '
          'menú ⋯ (estorbaba y en algunos reproductores no hacía nada).',
      'En Ghost, Ghost 2 y Constelación la letra no se traducía aunque '
          'estuviera activada.',
    ],
  ),
  GhostRelease(
    version: '1.6.66',
    date: '6 dic 2026',
    improvements: <String>[
      'El modo de audio ahora dice "HiFi / FLAC" u "Opus" (antes decía '
          'YouTube).',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.65',
    date: '6 dic 2026',
    improvements: <String>[
      'Fuentes de audio: Monochrome FLAC y JioSaavn vienen incluidas y podés '
          'agregar más servidores por si uno falla. Se prueban en el orden que '
          'elijas (arrastrando), con interruptor, botón para probar cada una y '
          'un puntito verde o rojo. La app detecta sola el tipo de servidor.',
      'Local: al dar el permiso elegís qué carpetas se muestran (o todas). '
          'Lo cambiás cuando querás con el botón de carpeta en Local.',
      'Traducir la letra en todos los reproductores: botón "Traducir" en la '
          'fila de atajos y en el menú ⋯ para activarla o desactivarla.',
      'El modo de audio (HiFi u Opus) y el bit-perfect ahora están solo '
          'en el Audio Lab (antes estaban repetidos en Sonido y calidad).',
    ],
    fixes: <String>[
      'HiFi: vuelve a sonar en FLAC con Monochrome (incluso Hi-Res 24-bit). '
          'Si un servidor no responde, se pasa de una vez al siguiente o a '
          'Opus, sin quedarse esperando.',
      'Se quitó un servidor HiFi que ya no existe y hacía esperar unos '
          'segundos antes del respaldo.',
    ],
  ),
  GhostRelease(
    version: '1.6.64',
    date: '5 dic 2026',
    improvements: <String>[
      'Biblioteca: tus playlists ahora van arriba de todo; las tarjetas de '
          'Canciones, Álbumes, Artistas y lo demás quedan debajo.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.63',
    date: '5 dic 2026',
    improvements: <String>[
      'Inicio más limpio: se quitó la barra gris de arriba y el botón de la '
          'cuenta (está en Ajustes). El fantasmita y el Recap quedan encima '
          'de la portada grande y se van al bajar.',
    ],
    fixes: <String>[
      'Se quitó el banner grande de "Tu Resumen": ya está el botón Recap '
          'arriba.',
      'Android: la app no compilaba por un dato del lector de audio que la '
          'versión instalada no trae.',
    ],
  ),
  GhostRelease(
    version: '1.6.62',
    date: '5 dic 2026',
    improvements: <String>[
      'Inicio nuevo: arriba va una portada grande que pasa sola. Al cambiar, '
          'la carátula hace zoom y el texto se desliza. Todo el inicio entra '
          'con una animación suave y arriba solo queda el fantasmita.',
      'Al azar: una ruleta de carátulas que bajan desde arriba, inclinadas en '
          '3D. Frenan poco a poco con clics de vibración y caen en una canción '
          'con rebote y un anillo de luz. Está en la portada grande y en el '
          'botón flotante.',
      'Mantené presionado el reproductor para elegir otro reproductor: salen '
          'todos con su vista previa animada y tocás el que querés.',
      'Biblioteca rediseñada: tarjetas de Canciones, Playlists, Álbumes y '
          'Artistas con portaditas, Me gusta, Agregadas recientemente y tus '
          'géneros. Las tarjetas de Música local tienen el mismo diseño nuevo.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.61',
    date: '5 dic 2026',
    improvements: <String>[
      'Géneros en Tu biblioteca: tarjetas de colores con cada género que '
          'traen tus archivos (Rock, Reggaetón, Pop…). Al abrir uno, sus '
          'canciones con Reproducir y Aleatorio.',
      'Los álbumes ahora van en su orden real (disco y número de pista) y '
          'muestran el año. Los álbumes recopilatorios se juntan por el '
          'artista del álbum.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.60',
    date: '5 dic 2026',
    improvements: <String>[
      'Tu biblioteca ordenada: en Música local ahora tenés Canciones (de la A '
          'a la Z con barra de letras para saltar), Álbumes, Artistas y '
          'Recientes. Junta la música del teléfono o la PC con tus descargas, '
          'con página de cada álbum y de cada artista, Reproducir y Aleatorio.',
      'iPhone: botón "Agregar" para traer canciones desde Archivos. También '
          'podés ponerlas directo en Archivos → En mi iPhone → GhostMusic.',
    ],
    fixes: <String>[
      'En el iPhone la música local no cargaba nunca. Ahora lee las canciones '
          'que pongas en la carpeta de GhostMusic en Archivos.',
    ],
  ),
  GhostRelease(
    version: '1.6.59',
    date: '5 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'La etiqueta de calidad ya no dice "HIFI / Sin pérdida 24-bit" cuando '
          'lo que suena es AAC (pasaba sobre todo en el iPhone). Ahora muestra '
          'el códec real (AAC, Opus, MP3) con sus kbps, y "sin pérdida" solo '
          'cuando de verdad es FLAC/ALAC.',
      'Las canciones bajadas en M4A ya no salen como HiFi en las listas: '
          'salen como AAC.',
    ],
  ),
  GhostRelease(
    version: '1.6.58',
    date: '5 dic 2026',
    improvements: <String>[
      'Android Auto: GhostMusic aparece en la pantalla del carro con Seguir '
          'escuchando, Favoritos, Tus playlists (con Reproducir todo y '
          'Aleatorio) y Descargas. También funciona la búsqueda por voz: '
          '"Ok Google, poné … en GhostMusic".',
      'Android TV / Google TV: el mismo APK se instala en la tele y sale en el '
          'inicio con su banner. Los botones del control (⏯ ⏭ ⏮ ⏩ ⏪) '
          'funcionan en toda la app y el botón Menú abre el nuevo Modo TV: '
          'portada grande, la hora y botones gigantes que se iluminan con el '
          'control. Ajustes → Auto y TV.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.57',
    date: '5 dic 2026',
    improvements: <String>[
      'Estudio del reproductor: elegí hasta 5 atajos (Audio Lab, Modo DJ, '
          'Temporizador, Video, Mix It, AutoEQ, Vibración…) que salen debajo '
          'de los controles en todos los reproductores, en el orden que '
          'quieras. También podés esconder la etiqueta de calidad y la barra '
          'de volumen. Ajustes → Estudio del reproductor o menú ⋯.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.56',
    date: '5 dic 2026',
    improvements: <String>[
      'Conectar dispositivos: controlá GhostMusic de la PC (u otro teléfono) '
          'desde tu cel por Wi-Fi con un QR: play, pausa, siguiente, adelantar y '
          'volumen. También podés mandarle lo que suena en tu cel para que siga '
          'allá, o controlarlo desde cualquier navegador. Ajustes → Conectar '
          'dispositivos.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.55',
    date: '5 dic 2026',
    improvements: <String>[
      'Pasar a otro teléfono: toda tu biblioteca (playlists, Me gusta, '
          'historial, ajustes y descargas) viaja por Wi-Fi escaneando un QR. '
          'Sirve entre iPhone, Android y PC. Ajustes → Descargas y '
          'almacenamiento.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.54',
    date: '5 dic 2026',
    improvements: <String>[
      'Descargas automáticas: elegí playlists (también Me gusta) y se bajan '
          'solas; cuando les agregás canciones, se bajan las nuevas. En Android '
          'podés pedir que sea solo con Wi-Fi. Ajustes → Descargas y '
          'almacenamiento.',
    ],
    fixes: <String>[
      'GitHub: arreglado el error que no dejaba compilar iPhone y Linux.',
    ],
  ),
  GhostRelease(
    version: '1.6.53',
    date: '5 dic 2026',
    improvements: <String>[
      'Importar: nuevo "Cualquier enlace" que reconoce solo si es de Spotify, '
          'YouTube, Apple Music, Deezer o SoundCloud.',
      'Importar playlists y álbumes de YouTube / YouTube Music (directo, sin '
          'buscar canción por canción) y de SoundCloud.',
    ],
    fixes: <String>[
      'Android: "Importar playlists" ya no se esconde si no iniciaste sesión '
          'en YouTube Music.',
    ],
  ),
  GhostRelease(
    version: '1.6.52',
    date: '5 dic 2026',
    improvements: <String>[
      'Android: la salida Bluetooth muestra el códec real con el que suenan '
          'tus audífonos (LDAC, aptX, aptX HD, AAC, SBC, LC3) con su calidad, '
          'frecuencia y bits.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.51',
    date: '5 dic 2026',
    improvements: <String>[
      'Android: letra flotante encima de otras apps (se arrastra y se cierra '
          'con la ✕).',
      'Android: letra en la notificación; en Android 16 sale en vivo en la '
          'barra de arriba y en la pantalla de bloqueo.',
      'Letras → ajustes → Fuera de la app.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.50',
    date: '5 dic 2026',
    improvements: <String>[
      'Traducir la letra a cualquier idioma: al prender Traducir aparece la '
          'bandera; tocála y elegí (inglés, portugués, japonés, coreano y más).',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.49',
    date: '5 dic 2026',
    improvements: <String>[
      'Letras sin tiempos ahora se ven sincronizadas: se reparten solas a lo '
          'largo de la canción (aproximado).',
      'Sincronizar tocando: tocá un botón cuando empieza cada línea y la letra '
          'queda exacta para esa canción. Letras → ajustes → Sincronía.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.48',
    date: '5 dic 2026',
    improvements: <String>[
      'Sincronía del video por canción: si el video oficial trae una intro, '
          'lo adelantás o atrasás (Video de esta canción → Sincronía).',
      'El video completo ahora sigue a la canción suave: si se desfasa un '
          'poquito se acelera o frena sin saltos, y también sigue la velocidad '
          'de la canción en el celular.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.47',
    date: '5 dic 2026',
    improvements: <String>[
      'Video de esta canción: menú ⋯ del reproductor. Elegí Automático, Sin '
          'video o cualquier video de la lista; queda guardado para esa canción.',
    ],
    fixes: <String>[
      'Videos equivocados: ahora sale el video oficial que YouTube Music liga '
          'a cada canción (el del botón Canción / Video), sin adivinar.',
    ],
  ),
  GhostRelease(
    version: '1.6.46',
    date: '5 dic 2026',
    improvements: <String>[
      'DAC USB bit-perfect (Android 14+): el DAC recibe cada canción en su '
          'frecuencia exacta, sin que Android la mezcle; se ajusta solo en cada '
          'canción. Audio Lab → DAC USB bit-perfect.',
      'PC: modo bit-perfect (exclusivo, sin filtros ni remuestreo).',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.45',
    date: '5 dic 2026',
    improvements: <String>[
      'Mix It (Modo DJ parte 3): editor de mezclas por canción. Marcá la '
          'Salida (dónde empieza a entrar la siguiente), la Entrada (desde '
          'dónde arranca cuando entra mezclada, para saltar intros), el largo '
          'y el estilo del cambio. Menú ⋯ del reproductor → Mix It.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.44',
    date: '5 dic 2026',
    improvements: <String>[
      'Modo DJ (parte 2): mide el ritmo (BPM) de la canción y el cambio dura '
          '8 compases. Si la canción se apaga sola al final, la siguiente '
          'entra ahí, sin silencios raros.',
      'En PC el Modo DJ detecta el final de la canción (el ritmo solo en '
          'iPhone y Android).',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.43',
    date: '5 dic 2026',
    improvements: <String>[
      'Modo DJ (parte 1): los cambios entre canciones suenan como de DJ. '
          'Estilos: Cambio de bajos (a la mitad se pasan el bajo), Barrido '
          '(la que se va se queda sin bajos) y Suave. Audio Lab → Modo DJ.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.42',
    date: '5 dic 2026',
    improvements: <String>[
      'Vibración al ritmo (iPhone y Android): el celular vibra con cada golpe '
          'de bajo de la canción. Elegís la fuerza y qué tantos golpes. '
          'Audio Lab → Vibración al ritmo.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.41',
    date: '5 dic 2026',
    improvements: <String>[
      'Sala y 8D (Audio Lab): elegí una sala (Cuarto, Estudio, Salón, '
          'Iglesia o Estadio) y cuánta sala querés, y la música suena como '
          'si estuvieras ahí.',
      'Sonido 8D: la música da vueltas alrededor de tu cabeza; elegís qué '
          'tan rápido gira. Mejor con audífonos.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.40',
    date: '5 dic 2026',
    improvements: <String>[
      'AutoEQ: elegí el modelo de tus audífonos (más de 6000 medidos) y el '
          'ecualizador se ajusta solo para que suenen parejos y limpios. '
          'Audio Lab → AutoEQ.',
      'Si tus audífonos están conectados, GhostMusic te sugiere su perfil.',
    ],
    fixes: <String>[
      'Arreglado el historial de cambios de la 1.6.39.',
    ],
  ),
  GhostRelease(
    version: '1.6.39',
    date: '5 dic 2026',
    improvements: <String>[
      'Sonido de esta canción: guardá velocidad, tono y ecualizador para una '
          'canción sola; se aplican solos cada vez que suena (menú ⋯ del '
          'reproductor o Audio Lab → Esta canción).',
      'Velocidad y tono ahora también en iPhone y PC (antes solo Android).',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.38',
    date: '4 dic 2026',
    improvements: <String>[
      'Apoyá GhostMusic: botoncito de Ko-fi en Ajustes, debajo de tu nombre.',
      'Descargas en segundo plano: en Android siguen aunque salgas de la app, '
          'con su barra de progreso en las notificaciones.',
      'En iPhone: aviso en notificaciones de cómo van las descargas y '
          'cuando terminan.',
      'Android: las actualizaciones nuevas se bajan e instalan desde la '
          'misma app.',
      'Android: compartir con sonido y con el video moviéndose detrás de la '
          'tarjeta, igual que en iPhone.',
    ],
    fixes: <String>[
      'PC: la fila "Salida" muestra el nombre de tus parlantes o audífonos '
          '(ya no un código raro) y no se sale del cuadro.',
      'PC: "Directo" solo aparece si el modo exclusivo está activado.',
      'Tarjeta de calidad: la frecuencia ya sale también en los Hi-Res.',
      'Ghost AI se apaga por ahora en Android y PC (vuelve más adelante).',
    ],
  ),
  GhostRelease(
    version: '1.6.37',
    date: '4 dic 2026',
    improvements: <String>[
      'Descargas: ahora se bajan 3 canciones a la vez y, si descargas dos '
          'álbumes, los dos avanzan por turnos (ya no se corta el primero).',
      'Indicador de descargas: un circulito arriba a la derecha con una '
          'flechita animada y cuántas van; tócalo para ver la lista y '
          'cancelar.',
      'En la PC, el botón de GhostMusic en la barra de tareas se va llenando '
          'mientras descarga.',
    ],
    fixes: <String>[
      'El video de fondo ya no pone videos que no son: parodias, '
          'caricaturas, videos de letra o traducidos quedan fuera. Si no hay '
          'video oficial, se queda la carátula.',
      'Compartir con sonido ya no falla cuando el reproductor está en modo '
          'solo video.',
      'Compartir con el video detrás en iPhone: ahora se baja el video en '
          'MP4 y el iPhone sí lo puede armar.',
    ],
  ),
  GhostRelease(
    version: '1.6.36',
    date: '2 dic 2026',
    improvements: <String>[
      'Ecualizador en iPhone: el Laboratorio de audio ya cambia el sonido de '
          'verdad (10 bandas, graves, volumen y sonido 3D).',
      'Ecualizador en PC y Linux: el Laboratorio de audio ahora funciona '
          'también en la computadora.',
      'Karaoke en iPhone: quita la voz de la canción.',
      'Letras: botón nuevo para traducir la letra con un toque; la '
          'traducción sale debajo de cada línea.',
      'Inicio: sección nueva "Lanzamientos de tus artistas" con lo más '
          'nuevo de los artistas que más escuchas.',
      'Ajustes completos aunque no hayas entrado con tu cuenta de Google.',
    ],
    fixes: <String>[
      'Traducción de letras: si una línea no se puede traducir se queda en '
          'su idioma y ya no falla toda la letra.',
    ],
  ),
  GhostRelease(
    version: '1.6.35',
    date: '2 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'Modo solo video: arriba, detrás de la hora, ya no queda una franja '
          'más clara.',
    ],
  ),
  GhostRelease(
    version: '1.6.34',
    date: '2 dic 2026',
    improvements: <String>[
      'Música aleatoria nueva, estilo Mochy: en el cuadro de cristal las '
          'carátulas pasan una tras otra, el color de fondo cambia con cada '
          'una y la que queda es la que suena.',
    ],
    fixes: <String>[
      'Ghost y Ghost 2 con video: ya no queda una franja de otro color '
          'arriba, detrás de la hora.',
    ],
  ),
  GhostRelease(
    version: '1.6.33',
    date: '2 dic 2026',
    improvements: <String>[
      'Ruleta de música aleatoria: la ruedita de aleatorio ahora va abajo a '
          'la derecha. Al tocarla se abre un cuadro de cristal; dale "Girar", '
          'las carátulas dan vueltas y la que queda arriba es la que suena.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.32',
    date: '2 dic 2026',
    improvements: <String>[
      'Inicio: Radio y Podcasts ahora va abajo, con las primeras 7 emisoras y '
          '7 podcasts, y su botón "Ver más".',
      'El botón de mezcla aleatoria ahora es una ruedita pequeña.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.31',
    date: '2 dic 2026',
    improvements: <String>[
      'Nuevo: Radio y Podcasts. En Inicio, la sección "Radio y Podcasts" te '
          'lleva a miles de emisoras en vivo (El Salvador primero, por género '
          'o buscando) y a podcasts: buscalos, suscribite y seguí donde te '
          'quedaste.',
      'Guardá tus emisoras favoritas con el corazón; salen en Inicio para '
          'ponerlas con un toque.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.30',
    date: '2 dic 2026',
    improvements: <String>[
      'Ya no hace falta cuenta: Inicio, Buscar y tu Biblioteca funcionan sin '
          'iniciar sesión. Entrar con Google ahora es opcional, para ver tus '
          'recomendaciones y traer tus playlists.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.29',
    date: '1 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'Al pasar a la siguiente canción, la carátula sale cuadrada desde el '
          'primer segundo (antes salía un momento alargada, como miniatura '
          'de YouTube).',
    ],
  ),
  GhostRelease(
    version: '1.6.28',
    date: '1 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'Compartir en estilo "Video": el video ahora sí sale moviéndose detrás '
          'de la tarjeta (antes salía solo la carátula). Si algo falla, la '
          'app te dice por qué.',
    ],
  ),
  GhostRelease(
    version: '1.6.27',
    date: '1 dic 2026',
    improvements: <String>[
      'Compartir como Spotify (iPhone): nuevo estilo "Video" con el video '
          'musical moviéndose detrás de la tarjeta. "Compartir video con la '
          'canción" arma un video de 15 segundos con la canción sonando, '
          'listo para Estados de WhatsApp, Historias de Instagram, etc.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.26',
    date: '1 dic 2026',
    improvements: <String>[
      'Modo solo video, como Spotify: cuando la canción tiene video, a los '
          'pocos segundos se esconden los controles y queda lo mínimo '
          '(cerrar, menú, carátula, nombre, botón + y la barrita). Tocá la '
          'pantalla para ver todo otra vez.',
      'Tu Resumen: las canciones ahora se cruzan suave (crossfade), sin '
          'silencio entre una y otra.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.25',
    date: '1 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'Tu Resumen: la música vuelve a sonar como antes (se regresó al '
          'reproductor que sí funcionaba en el iPhone).',
    ],
  ),
  GhostRelease(
    version: '1.6.24',
    date: '1 dic 2026',
    improvements: <String>[
      'PC: el reproductor GhostMusic ahora tiene botón para regresar arriba '
          'a la izquierda.',
    ],
    fixes: <String>[
      'Vinilo: la portada animada de Apple Music ya no tapa toda la pantalla; '
          'se ve el disco.',
    ],
  ),
  GhostRelease(
    version: '1.6.23',
    date: '1 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'Estadísticas abre en "Todo el año" en vez del mes actual (el 1 de '
          'diciembre parecía que solo llevabas unos minutos escuchados).',
    ],
  ),
  GhostRelease(
    version: '1.6.22',
    date: '1 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'iPhone: la música de Tu Resumen ahora sale por el mismo camino que tus '
          'canciones (HiFi, JioSaavn o YouTube) y suena aunque el teléfono '
          'esté en silencio o no hubiera nada sonando antes.',
    ],
  ),
  GhostRelease(
    version: '1.6.21',
    date: '1 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'iPhone: la música de Tu Resumen no sonaba. Ahora usa el mismo motor '
          'de audio que tus canciones, y si una canción no tiene video '
          'musical la busca directo y empieza cerca del coro.',
    ],
  ),
  GhostRelease(
    version: '1.6.20',
    date: '1 dic 2026',
    improvements: <String>[],
    fixes: <String>[
      'PC y Linux: el botón de velocidad (1x) ya no queda flotando arriba en '
          'medio; ahora está a la par de Música / Video.',
    ],
  ),
  GhostRelease(
    version: '1.6.19',
    date: '1 dic 2026',
    improvements: <String>[
      'Reproducción automática (como Spotify): cuando se acaba la canción o '
          'la lista, GhostMusic sigue con música parecida en vez de quedarse '
          'pausada. Se puede apagar en Ajustes.',
      'Tu Resumen termina con una despedida animada: "Te esperamos en el '
          'próximo año para seguir escuchando música juntos".',
      'Tu Resumen solo aparece del 25 de noviembre al 31 de diciembre. En '
          'Inicio sale en grande una sola vez y después queda una barrita.',
      'Los reproductores cambian de nombre: Cristal ahora es liquid-music, '
          'Prisma es Ghost y Lienzo es Ghost 2.',
      'Al entrar ahora dice "Continuar con Google".',
      'Se quitó la etiqueta PREMIUM del perfil (tu nombre dorado se queda).',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.18',
    date: '30 nov 2026',
    improvements: <String>[
      'Tu Resumen con música: mientras ves las historias suena el coro de '
          'tus canciones más escuchadas (cambia según la historia, como en '
          'Wrapped). Lo que estabas oyendo se pausa y vuelve al salir. '
          'Botón para silenciar arriba.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.17',
    date: '30 nov 2026',
    improvements: <String>[
      'Tu Resumen renovado, estilo Wrapped: fondos de colores que se mueven, '
          'números que cuentan solos, portadas que giran y entran animadas, '
          'tu hora favorita y una tarjeta final con tu top.',
      'Compartí tu Resumen: cada historia tiene "Compartir" y sale como '
          'imagen con la marca GhostMusic, lista para WhatsApp, Instagram y '
          'cualquier app.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.16',
    date: '30 nov 2026',
    improvements: <String>[
      'Mezcla para vos: en Inicio hay un botón de aleatorio que pone música '
          'al azar según tus gustos (Me gusta, lo que más escuchás y tus '
          'recomendaciones) y después sigue con canciones parecidas.',
      'Créditos de la canción: en el menú ⋯ del reproductor, "Ver créditos" '
          'muestra quién la canta, la compuso y la produjo, el álbum y el año.',
      'Tu nombre dorado con brillo y la etiqueta PREMIUM del perfil se '
          'quedan siempre.',
    ],
    fixes: <String>[
      'Compartir: ya no sale bloqueado en canciones HiFi o de otras fuentes. '
          'Si la canción no tiene enlace de YouTube se comparte una búsqueda '
          'con el título y el artista, que abre en WhatsApp y cualquier app.',
    ],
  ),
  GhostRelease(
    version: '1.6.15',
    date: '30 nov 2026',
    improvements: <String>[
      'Blend: juntá tus gustos con un amigo (Biblioteca › Blend). GhostMusic '
          'arma una playlist con lo de los dos y se actualiza sola.',
      'Códigos QR con el fantasmita: compartí una canción (menú ⋯) o una '
          'playlist (su menú ⋯ › Compartir con QR) y escanealos desde '
          'Biblioteca › Escanear QR.',
      '"No me gusta": desde el menú ⋯ marcá las canciones que no querés '
          'oír; GhostMusic se las salta cuando vienen en la cola.',
      'Ghost AI arma playlists: pedile "armame una playlist para el gym" y '
          'la crea en tu Biblioteca y la pone a sonar.',
      'Filtros en "Me gusta": Recientes, Descargadas, Por internet, Cortas, '
          'Las primeras y tus artistas favoritos.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.14',
    date: '30 nov 2026',
    improvements: <String>[
      'Cola como en Spotify: en el menú ⋯ de cada canción están '
          '"Reproducir a continuación" y "Agregar a la cola". En el celular '
          'también podés deslizar la canción: a la derecha la agrega a la '
          'cola y a la izquierda la pone a continuación.',
      'Añadir a playlist: ahora podés marcar varias playlists a la vez y '
          'hasta crear una nueva desde ahí mismo.',
      'Fijar playlists: mantené presionada una playlist en la Biblioteca (o '
          'usá su menú ⋯) para fijarla arriba. Hasta 20 fijadas, con un pin.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.13',
    date: '30 nov 2026',
    improvements: <String>[
      'Portada animada de Apple Music a pantalla completa: si la canción '
          'tiene portada animada, se ve en toda la pantalla detrás del '
          'reproductor (tocá la pantalla para esconder los controles). Si no '
          'tiene, queda la portada cuadrada de siempre.',
      'El reproductor llega hasta arriba: el fondo, el video y la portada '
          'animada ahora se ven también detrás de la hora y la batería, sin '
          'la franja negra.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.12',
    date: '30 nov 2026',
    improvements: <String>[
      'Descargar todo: en cada álbum, playlist o mix hay un botón para '
          'bajar todas las canciones de una sola vez.',
      'GhostMusic ahora es gratis en todos lados: ya no pide códigos de '
          'activación y todo viene desbloqueado.',
      'Aviso de actualización: cuando haya una versión nueva en GitHub, la '
          'app te avisa al abrirla.',
    ],
    fixes: <String>[
      'iPhone: en el crossfade la canción que se iba ya no "se regresa" '
          'unos segundos ni se repite el final; se corta limpio y queda la '
          'nueva.',
    ],
  ),
  GhostRelease(
    version: '1.6.11',
    date: '30 nov 2026',
    improvements: <String>[
      'Vuelve el Hi-Res de 24 bits: GhostMusic busca primero en '
          'tracks.monochrome.st (el archivo FLAC completo, a veces 24 bits) '
          'y deja los servidores nuevos solo de respaldo.',
      'Video de fondo a pantalla completa: los videos horizontales se '
          'acercan para que ya no se vean las franjas negras de cine.',
    ],
    fixes: <String>[
      'La búsqueda HiFi ya no se queda vacía esperando servidores caídos '
          '(solo salía Opus).',
      'Se quitaron los servidores qqdl.site, que redirigían a páginas '
          'ajenas.',
    ],
  ),
  GhostRelease(
    version: '1.6.10',
    date: '29 nov 2026',
    improvements: <String>[
      'Android: "Guardar en el almacenamiento" ahora viene apagado. Las '
          'descargas se quedan solo dentro de la app; si lo encendés en '
          'Personalizar, se copian también a Música › GhostMusic del '
          'teléfono.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.6.9',
    date: '29 nov 2026',
    improvements: <String>[],
    fixes: <String>[
      'Canciones descargadas sin internet: ya cargan. Con el modo HiFi '
          'activo la app se saltaba las descargas que no eran FLAC para '
          'buscar el HiFi, y sin internet no sonaba nada. Ahora, sin '
          'internet, usa la descarga.',
    ],
  ),
  GhostRelease(
    version: '1.6.8',
    date: '29 nov 2026',
    improvements: <String>[
      'PC: la barra de navegación ahora va abajo y flotando, como en el '
          'celular, con los íconos nuevos.',
      'PC: llega todo el rediseño (ajustes con vista previa, biblioteca, '
          'local, letras, la tuerca de la letra y Explorar todo) y el '
          'reproductor GhostMusic nuevo, centrado en pantallas anchas.',
      'Android: Audio Lab rediseñado, con tarjetas de color, íconos en '
          'círculos y controles nuevos.',
    ],
    fixes: <String>[
      'HiFi primero en PC y Android: si el modo HiFi está activo, siempre se '
          'busca el FLAC antes de usar YouTube (en PC se saltaba esa '
          'búsqueda con canciones que ya traían dirección).',
      'Elegir HiFi / FLAC en Calidad de audio del Audio Lab ahora sí activa '
          'el modo HiFi.',
      'Portadas descargadas: cargan sin internet y no se pierden al '
          'actualizar la app en iPhone.',
    ],
  ),
  GhostRelease(
    version: '1.6.7',
    date: '29 nov 2026',
    improvements: <String>[
      'HiFi actualizado a como funciona Monochrome hoy: ahora usa varios '
          'servidores FLAC (el oficial api.monochrome.tf y otros de '
          'respaldo). Si uno falla prueba el siguiente y recuerda el que '
          'funcionó.',
      'La búsqueda HiFi también usa los servidores nuevos y trae la portada '
          'del álbum.',
    ],
    fixes: <String>[
      'Menos caídas a AAC: el servidor viejo (tracks.monochrome.st) ya casi '
          'no respondía y quedó solo de respaldo.',
    ],
  ),
  GhostRelease(
    version: '1.6.6',
    date: '29 nov 2026',
    improvements: <String>[],
    fixes: <String>[
      'Adelantar canción: ya no se regresa a la anterior ni suena la canción '
          'vieja con el video de la nueva. Si el FLAC de una canción HiFi no '
          'responde, se busca en YouTube y suena igual.',
      'HiFi: una canción que una vez sonó en AAC ya no se queda en AAC para '
          'siempre; la próxima vez se vuelve a intentar el FLAC.',
      'El FLAC se espera hasta 7 segundos (antes podían ser 18) para que el '
          'cambio de canción no se trabe.',
    ],
  ),
  GhostRelease(
    version: '1.6.5',
    date: '29 nov 2026',
    improvements: <String>[
      'Compartir con la canción (iPhone): ahora se comparte la carátula tal '
          'como la ves (Degradado, Vinilo o Póster, con el sello de '
          'GhostMusic) con 30 segundos de la canción sonando. Se manda como '
          'archivo, sin enlaces.',
    ],
    fixes: <String>[
      'Se quitó el video con el clip de fondo, que fallaba al armarse.',
    ],
  ),
  GhostRelease(
    version: '1.6.4',
    date: '29 nov 2026',
    improvements: <String>[
      'Búsqueda: los cuadros de Explorar todo tienen estilo nuevo, con la '
          'portada de la playlist inclinada en la esquina en vez de una '
          'imagen de video con textos encima.',
    ],
    fixes: <String>[
      'Compartir como video (iPhone): ya se crea. Antes intentaba bajar un '
          'video que el iPhone no puede editar; ahora baja un MP4 con el '
          'sonido de la canción.',
    ],
  ),
  GhostRelease(
    version: '1.6.3',
    date: '29 nov 2026',
    improvements: <String>[
      'Reproductor GhostMusic rediseñado: portada redondeada con brillo del '
          'color de la app, botón de play con degradado, barra y controles '
          'del color de la app, botones de cristal arriba y tarjeta de letra '
          'nueva.',
      'Letras con identidad propia: encabezado nuevo, la línea que suena '
          'lleva una barra del color de la app y el botón de ajustes cambió.',
      'Ajustes de la letra (la tuerca) rediseñados: Sincronía, Alineación '
          'con vista previa, Romanizar, Traducir y Compartir en tarjetas.',
      'Biblioteca nueva: tus playlists en cuadrícula, carpetas en burbujas '
          'con íconos de color y botón Nueva.',
      'Música local renovada: tarjeta de todas las canciones, carpetas en '
          'burbujas y botón de play nuevo.',
      'Íconos nuevos en la barra de navegación.',
    ],
    fixes: <String>[
      'Se quitaron los restos del diseño viejo en Local y en el reproductor.',
    ],
  ),
  GhostRelease(
    version: '1.6.2',
    date: '29 nov 2026',
    improvements: <String>[
      'Playlists compartidas (para parejas o amigos): compartí una playlist '
          'con un código y lo que uno agrega o quita le aparece al otro. '
          'Está en Escuchar juntos > Playlists compartidas.',
      'Compartir como video (iPhone): un video vertical con el clip del '
          'video musical atrás, la canción sonando y la portada al frente, '
          'listo para WhatsApp o Instagram. Ya no se comparten enlaces.',
      'HiFi: ahora se espera más por el FLAC (y se intenta dos veces) antes '
          'de pasar a Opus, y el servidor nunca se bloquea mientras buscás '
          'la canción que vas a escuchar.',

      'Ajustes renovados con vista previa: Color de la app (gotas de dos '
          'tonos), Efecto de la app (Color, Sombra, Cristal), estilo de la '
          'portada, mini reproductor y su fondo, y Mostrar códec y calidad.',
      'Mini reproductor nuevo: Flotante, una tarjeta separada de los bordes.',
      'Apariencia de letras, idioma, privacidad, cuentas y Live con diseño '
          'nuevo; la conexión a Live ahora muestra su estado en una tarjeta.',
    ],
    fixes: <String>[
      'Crossfade en iPhone: ya no se distorsiona el cambio de canción; una '
          'baja y la otra sube suave sin saturar.',
      'Letras al deslizar hacia arriba: ya no se quedan a medias detrás de '
          'la portada.',
      'Escuchar juntos: ahora sí pone la canción de la otra persona (antes '
          'no funcionaba con canciones HiFi ni descargadas).',
    ],
  ),
  GhostRelease(
    version: '1.6.1',
    date: '29 nov 2026',
    improvements: <String>[
      'Modo HiFi desde Ajustes: la búsqueda muestra todas las canciones; las '
          'que existen en FLAC suenan en FLAC y las demás en Opus. Ya no hay '
          'que elegir HiFi u Opus en la búsqueda.',
      'Canvas y modo Video eligen mejor el video: primero el video oficial, '
          'y se evitan los videos de letra, "audio", visualizer, en vivo y '
          'covers.',
      'En iPhone la velocidad va a la par del botón de cerrar de arriba.',
    ],
    fixes: <String>[
      'La búsqueda HiFi ya no sale vacía en la segunda búsqueda (un servidor '
          'lento ya no apaga el FLAC por 15 minutos).',
      'Inicio: las canciones ya no desaparecen solas ni quedan estantes con '
          'una sola canción.',
      'Al tocar la pantalla para ver el video se esconden todos los botones, '
          'también la flecha, la velocidad y Música/Video.',
      'Se quitó el segundo botón de cerrar en Prisma, Lienzo, Constelación y '
          'Spotify, y Música/Video se esconde cuando abrís la letra.',
      'La salida por cable solo dice "Lossless real" si el archivo también es '
          'sin pérdida (con AAC u Opus dice "sin compresión extra").',
      'El texto de Hi-Res ahora dice bien los bits y kHz (por ejemplo 24 bits '
          'a 44.1 kHz).',
    ],
  ),
  GhostRelease(
    version: '1.6.0',
    date: '28 nov 2026',
    improvements: <String>[
      'Inicio nuevo estilo BitChord: el logo grande con el botón Recap, '
          '"Top Picks para ti" con tarjetas altas, "Recientes" en páginas de '
          '4 canciones, "Encuentra tu mood" y estantes con portadas '
          'cuadradas.',
      'Ajustes rehechos desde cero estilo Mochy: "Ajustes" grande con el '
          'logo, buscador, tarjeta de Recomendado y una burbuja por apartado '
          'con su color y su dibujo. Cada opción aparece una sola vez.',
      'En el reproductor, a la par del nombre de la canción sale la calidad '
          '(OPUS, HIFI, FLAC, HI-RES); al tocarla se abre la información del '
          'audio.',
      'Inicio de sesión de Spotify dentro de la app: se abre la página real '
          'de Spotify, entrás con tu cuenta (correo, Google, Facebook o '
          'Apple) y ya podés pasar tus playlists. No hace falta Client ID.',
    ],
    fixes: <String>[
      'Portadas borrosas: ahora se pide la portada según el tamaño real de '
          'la pantalla y se usa una versión más nítida en las tarjetas.',
      'Ajustes repetidos: el crossfade, el ecualizador, la calidad, las '
          'portadas animadas, el estilo del reproductor y la fuente ya no '
          'salen dos veces.',
      'El inicio de sesión de Spotify ya no falla.',
    ],
  ),
  GhostRelease(
    version: '1.5.0',
    date: '28 nov 2026',
    improvements: <String>[
      'Dos reproductores nuevos: Prisma (vidrio con los colores de la '
          'portada) y Lienzo (portada o video de borde a borde). Al tocar '
          'Letra o deslizar la portada hacia arriba, la carátula sube y '
          'aparece la letra; Prisma la ilumina línea por línea y Lienzo la '
          'llena palabra por palabra estilo karaoke.',
      'Vinilo renovado: la portada cubre todo el disco y al cambiar de '
          'canción el brazo se levanta, el disco se va y se pone el nuevo.',
      'Botones editables: cambiá "Me encanta" por Descargar, Agregar a '
          'playlist, Compartir, Letra, Cola... y elegí el diseño de '
          'anterior / pausa / siguiente (Ajustes > Botones del reproductor o '
          'el ícono de ajustes en el reproductor).',
      'Video o portada animada en todos los reproductores (también '
          'Constelación). Tocá la pantalla para esconder los controles y ver '
          'solo el video; otro toque los regresa.',
      'Tocá la etiqueta de calidad (Hi-Res, FLAC, Opus) en el reproductor '
          'para ver toda la información del audio.',
      'En Inicio y Búsqueda la calidad ahora es un ícono pequeño con '
          'Hi-Res, FLAC u Opus (ya no dice YouTube).',
      'Letras Verso, Constelaciones y Línea ahora son exclusivas del '
          'reproductor Constelación.',
      'Audio Lab (Android): ecualizador de 10 bandas reales con curva que '
          'se arrastra, preamp, bajos, sonido 3D, volumen extra, normalizar '
          'volumen, escenarios (Concierto, Club, Carro...), velocidad y tono '
          '(Nightcore, Slowed) y transiciones con Crossfade y Automix. '
          'Reemplaza al ecualizador anterior.',
      'Ajustes nuevos: buscador, tu tarjeta GhostMusic, tiempo total '
          'escuchado, recomendado y la versión en grande.',
      'Inicio nuevo: tu última canción de borde a borde con botones de '
          'reproducir y aleatorio, y tarjetas para seguir escuchando.',
      'Importar playlists de Spotify (pantalla nueva para conectar tu '
          'cuenta), Deezer, Apple Music o una lista de texto.',
      'Estadísticas por mes y año (tiempo escuchado, artista dominante, a '
          'qué hora escuchás, tops) y "Tu Resumen" del año tipo historias.',
      'Escuchar juntos: creá una sala, pasá el código y escuchen la misma '
          'canción al mismo tiempo.',
      'Temporizador para dormir (también "al terminar esta canción") y nuevo '
          'diseño de botones "Flechas dobles".',
      'Más fluida en Android: se detectan los tirones según la pantalla '
          '(60/90/120 Hz), menos desenfoques en listas y las letras no gastan '
          'batería en pausa.',
    ],
    fixes: <String>[
      'Constelaciones: los signos del zodiaco (Piscis, Sagitario, Virgo y '
          'los demás) ahora se forman con sus estrellas reales.',
      'Se quitaron los reproductores Onda, Aurora y Espectro neón (si '
          'tenías uno, pasás a Prisma).',
    ],
  ),
  GhostRelease(
    version: '1.4.2',
    date: '20 nov 2026',
    improvements: <String>[
      'Todas las carátulas muestran la calidad del sonido: Inicio, '
          'recomendaciones, álbumes y playlists, Biblioteca y búsqueda '
          '(Lossless en dorado cuando el archivo lo es).',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.4.1',
    date: '20 nov 2026',
    improvements: <String>[
      'Ajustes nuevo y minimalista: tu perfil en grande con tu nombre, '
          'cuánto tiempo llevás escuchando, tu artista y tu canción favorita, '
          'y apartados animados (Sonido, Reproducción, Portadas animadas, '
          'Apariencia, Letras, Descargas, Cuentas, Privacidad, General).',
      'Portadas animadas: ahora elegís fácil entre Apple Music, Spotify '
          'Canvas, las dos o apagadas.',
      'Descargas: ves cuánto pesa cada canción descargada y el total.',
      'Inicio: arriba salen en grande las carátulas de lo escuchado '
          'recientemente, cada una con su calidad de audio (y dice Lossless '
          'cuando el archivo lo es).',
      'Letras Constelaciones: mientras suena música sin letra (intro o '
          'partes instrumentales) se va formando un signo del zodiaco; '
          'cuando vuelve la voz, la letra sale normal.',
    ],
    fixes: <String>[
      'iPhone: el modo karaoke ahora sí quita la voz del cantante.',
      'iPhone: saltar los minutos de silencio en canciones descargadas no '
          'funcionaba porque el iPhone no podía leer esos archivos para '
          'buscar el silencio; ya se leen bien.',
    ],
  ),
  GhostRelease(
    version: '1.4.0',
    date: '20 nov 2026',
    improvements: <String>[
      'iPhone: las canciones descargadas ahora se bajan en Opus (~160 kbps, '
          'lo mejor que da YouTube sin Premium) en vez de AAC 128. Si alguna '
          'no se puede, se baja en AAC como antes.',
    ],
    fixes: <String>[
      'iPhone: los minutos de silencio dentro de una canción (dura 3 min '
          'pero el audio 7) ahora sí se quitan: se revisa la canción entera, '
          'funciona aunque "Saltar silencios" esté apagado y también con '
          'crossfade.',
    ],
  ),
  GhostRelease(
    version: '1.3.9',
    date: '19 nov 2026',
    improvements: <String>[
      'iPhone: el botón de velocidad ahora está junto a la flechita de '
          'regresar.',
    ],
    fixes: <String>[
      'iPhone: el botón de velocidad tapaba el botón de video.',
      'Canciones que duraban 3 minutos pero el audio decía 7 (el resto era '
          'silencio): ahora pasa sola a la siguiente al terminar la canción.',
    ],
  ),
  GhostRelease(
    version: '1.3.8',
    date: '19 nov 2026',
    improvements: <String>[
      'iPhone: velocidad de la música de 0.5x a 2x sin cambiar el tono. '
          'Está en el reproductor (arriba a la derecha) y en Ajustes › Sonido.',
    ],
    fixes: <String>[],
  ),
  GhostRelease(
    version: '1.3.7',
    date: '19 nov 2026',
    improvements: <String>[
      'PC: velocidad de la música de 0.5x a 2x (sin cambiar el tono), en '
          'todos los reproductores y en la barra de abajo. El video sigue la '
          'misma velocidad.',
      'Ruta alterna más fuerte: también funciona en redes que cortan la '
          'conexión al ver el nombre del servidor.',
    ],
    fixes: <String>[
      'PC: en algunas redes las letras cargaban pero la música no sonaba.',
    ],
  ),
  GhostRelease(
    version: '1.3.6',
    date: '19 nov 2026',
    improvements: <String>[
      'Ruta alterna automática: si una red no deja conectar directo a '
          'YouTube, la app busca otro camino sola (búsqueda, portadas, '
          'música y video).',
      'Diagnóstico de Wi-Fi muestra por qué camino se conectó cada servidor.',
    ],
    fixes: <String>[
      'En algunas redes Wi-Fi la app no cargaba nada (sobre todo en PC).',
    ],
  ),
  GhostRelease(
    version: '1.3.5',
    date: '18 nov 2026',
    improvements: <String>[
      'Si una portada animada no carga por falta de internet, se vuelve a '
          'buscar en minutos (antes esperaba días).',
    ],
    fixes: <String>[
      'iPhone: algunas portadas animadas de Apple Music dejaron de salir en '
          'la pantalla de bloqueo, con y sin internet.',
    ],
  ),
  GhostRelease(
    version: '1.3.4',
    date: '18 nov 2026',
    improvements: <String>[
      'La aguja de Constelación lee el segundo directo del reproductor.',
    ],
    fixes: <String>[
      'Constelación: al dar pausa y play la aguja volvía al comienzo.',
      'Constelación: al pasar a otra canción la aguja se quedaba pegada al '
          'final.',
    ],
  ),
  GhostRelease(
    version: '1.3.3',
    date: '18 nov 2026',
    improvements: <String>[
      'La aguja del reproductor Constelación sigue al audio real: si la '
          'música se detiene, la aguja también.',
    ],
    fixes: <String>[
      'Reproductor Constelación: al cambiar de canción la aguja no volvía '
          'al comienzo.',
      'Crossfade: la siguiente canción volvía a empezar desde cero cuando '
          'terminaba la mezcla.',
      'A veces sonaban dos canciones a la vez y después se pausaba todo.',
    ],
  ),
  GhostRelease(
    version: '1.3.2',
    date: '18 nov 2026',
    improvements: <String>[
      'Android recibe todo lo nuevo: reproductor Constelación, tema Blanco y '
          'negro, video en ventanita, Spotify por link, letras sin internet, '
          'sincronización con YouTube Music y continuar escuchando entre '
          'equipos.',
      'Android: portada nítida y sin marco en la notificación y la pantalla '
          'de bloqueo.',
      'Diagnóstico de Wi-Fi también detecta el proxy del Wi-Fi en Android.',
    ],
    fixes: <String>[
      'Android: las canciones descargadas no sonaban sin internet.',
      'La portada de la notificación se veía borrosa en Android.',
    ],
  ),
  GhostRelease(
    version: '1.3.1',
    date: '18 nov 2026',
    improvements: <String>[
      'Continuar escuchando entre equipos: lo que suena en tu iPhone se ve '
          'en la PC (y al revés) con "Continuar aquí". Si pausás y cerrás la '
          'app en un equipo, al abrirla en el otro queda la misma canción en '
          'el segundo exacto. Usa tu cuenta de YouTube Music.',
      'iPhone: el modo Video carga con el formato de Apple (HLS), más rápido '
          'y estable.',
    ],
    fixes: <String>[
      'iPhone: en la sección de video se buscaba el video pero no cargaba.',
      'iPhone: a media canción la música se quedaba muda aunque la animación '
          'siguiera; ahora se recupera sola.',
    ],
  ),
  GhostRelease(
    version: '1.3.0',
    date: '18 nov 2026',
    improvements: <String>[
      'Cuenta de YouTube Music (Ajustes, arriba): tus playlists y tus "Me gusta" '
          'se sincronizan entre PC, iPhone y Android. Si das "Me gusta" en '
          'YouTube Music también aparece aquí.',
      'Las playlists hechas en GhostMusic (también las importadas de Spotify) '
          'se guardan en tu cuenta y se ven en todos tus equipos.',
      'Reproductor "Constelación": negro minimalista con letras en estrellas, '
          'verso o línea y portadas pixel, ASCII o halftone.',
      'Tema nuevo "Blanco y negro", elegante y minimalista.',
      'Video musical en ventanita con controles tipo YouTube. En PC: flechas '
          '±10 s, espacio pausa y F pantalla completa.',
      'Importar una playlist de Spotify con solo pegar el link.',
      'Saltar silencios, ahora también en PC e iPhone.',
      'Letras guardadas en el equipo para verlas sin internet.',
      'iPhone: portada animada de Apple Music en la pantalla de bloqueo, '
          'también sin internet.',
    ],
    fixes: <String>[
      'Las canciones descargadas no sonaban sin internet (se quedaba en '
          'silencio después de unas pocas).',
      'PC: no sonaba nada si la salida de audio elegida (DAC USB) no estaba '
          'conectada; ahora usa la de Windows sola.',
      'iPhone: portadas borrosas en la pantalla de bloqueo y la música que no '
          'salía en la isla dinámica.',
    ],
  ),
];

/// Muestra "Novedades" la primera vez que se abre cada versión nueva.
class GhostWhatsNewGate extends StatefulWidget {
  const GhostWhatsNewGate({required this.child, super.key});

  final Widget child;

  @override
  State<GhostWhatsNewGate> createState() => _GhostWhatsNewGateState();
}

class _GhostWhatsNewGateState extends State<GhostWhatsNewGate> {
  static const _seenKey = 'ghost_whats_new_seen_v1';

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      const current = AppConstants.appVersion;
      if (prefs.getString(_seenKey) == current) return;
      // Espera a que la pantalla principal termine de aparecer.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return;
      await prefs.setString(_seenKey, current);
      if (!mounted) return;
      await showGhostWhatsNew(context);
      // Ya no se pregunta la calidad al empezar: todo suena en Opus y HiFi /
      // FLAC se activa en el Audio Lab.
    } catch (error) {
      debugPrint('[GhostWhatsNew] $error');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// También se puede abrir a mano (por ejemplo desde Ajustes).
Future<void> showGhostWhatsNew(BuildContext context) {
  final release = ghostReleases.first;
  return showDialog<void>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      Widget section(String title, IconData icon, Color color, List<String> items) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 7, left: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(item, style: const TextStyle(height: 1.35))),
                  ],
                ),
              ),
          ],
        );
      }

      return AlertDialog(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Novedades de GhostMusic'),
            const SizedBox(height: 4),
            Text(
              'Versión ${release.version} · ${release.date}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.sizeOf(context).height * 0.6,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (release.intro != null) ...[
                  Text(release.intro!, style: const TextStyle(height: 1.4)),
                  const SizedBox(height: 14),
                ],
                section('Mejoras', Icons.auto_awesome_rounded, scheme.primary,
                    release.improvements),
                if (release.fixes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  section('Bugs arreglados', Icons.build_circle_rounded,
                      const Color(0xFF4DE3A1), release.fixes),
                ],
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('¡Listo!'),
          ),
        ],
      );
    },
  );
}

// ---------------------------------------------------------------------------
// ¿Qué tipo de oyente sos? (HiFi / FLAC u Opus)
// ---------------------------------------------------------------------------

/// Pregunta cómo le gusta escuchar la música y deja la calidad guardada.
/// Después se cambia en el Audio Lab.
Future<void> showGhostListeningChoice(BuildContext context) async {
  final sound = GhostSoundSettings.instance;
  await sound.load();
  if (!context.mounted) return;
  final hifi = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => const _ListeningChoiceDialog(),
  );
  if (hifi == null) return;
  if (hifi) {
    sound.setQuality(GhostAudioQuality.hifi);
    sound.setHifiMultiSource(true);
  } else {
    sound.setHifiMultiSource(false);
    sound.setQuality(GhostAudioQuality.high);
  }
  if (!context.mounted) return;
  if (hifi) {
    await _showHifiHeadsUp(context);
  } else {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text(
          'Listo, quedó en Opus: rápido y liviano. Si un día querés más '
          'calidad, cambialo en el Audio Lab.',
        ),
        duration: Duration(seconds: 4),
      ),
    );
  }
}

class _ListeningChoiceDialog extends StatelessWidget {
  const _ListeningChoiceDialog();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('¿Cómo te gusta escuchar tu música?'),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: MediaQuery.sizeOf(context).height * 0.65,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Hay dos tipos de personas: las que se fijan en cada detalle '
                'del sonido y las que solo quieren darle play y disfrutar. '
                'Las dos están bien 😄 Decime cuál sos vos y dejo la app '
                'lista para eso.',
                style: TextStyle(height: 1.4, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              _ChoiceCard(
                icon: Icons.graphic_eq_rounded,
                color: const Color(0xFF00E5A3),
                title: 'Me gusta la alta calidad',
                tag: 'HiFi / FLAC',
                body: 'Sonido sin pérdida, como sale del estudio. Se nota '
                    'más con buenos audífonos, parlantes o un DAC. Gasta más '
                    'datos y las canciones pesan más.',
                onTap: () => Navigator.of(context).pop(true),
              ),
              const SizedBox(height: 10),
              _ChoiceCard(
                icon: Icons.headphones_rounded,
                color: const Color(0xFF7C9CFF),
                title: 'Solo quiero disfrutar',
                tag: 'Opus',
                body: 'Suena muy bien, empieza al instante y gasta poquitos '
                    'datos. Perfecto para el día a día, el bus o el carro.',
                onTap: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(height: 12),
              Text(
                'Lo podés cambiar cuando querás en el Audio Lab › Modo y '
                'calidad de audio.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.tag,
    required this.body,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String tag;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: color.withValues(alpha: 0.55)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Elegir $tag',
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      body,
                      style: TextStyle(
                        height: 1.35,
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _showHifiHeadsUp(BuildContext context) async {
  final exporter = PhoneMusicExporter.instance;
  await exporter.load();
  if (!context.mounted) return;
  final phone = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  final saving = exporter.enabled.value;
  final activate = await showDialog<bool>(
    context: context,
    builder: (context) {
      Widget point(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Icon(Icons.circle, size: 7, color: Color(0xFF00E5A3)),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(height: 1.4))),
          ],
        ),
      );
      return AlertDialog(
        title: const Text('¡Felicidades! Quedaste en HiFi / FLAC 🎧'),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 480,
            maxHeight: MediaQuery.sizeOf(context).height * 0.6,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Desde ahora cada canción se busca en calidad sin pérdida. '
                  'Antes de que le des play, unas cositas que es bueno saber:',
                  style: TextStyle(height: 1.4),
                ),
                const SizedBox(height: 14),
                point(
                  'Algunas canciones pueden tardar un poquito más en empezar: '
                  'los archivos FLAC son más grandes y toman un par de '
                  'segundos en cargar.',
                ),
                point(
                  'No todas las canciones existen en FLAC. Si una no se '
                  'encuentra, suena en Opus para que nunca te quedés sin '
                  'música. La etiqueta del reproductor te dice en cuál está.',
                ),
                if (phone)
                  point(
                    saving
                        ? 'Ojo con el espacio: una canción en FLAC puede pesar '
                              '30 MB o más, y tenés activado "Guardar en el '
                              'almacenamiento", así que cada descarga también '
                              'se copia a tu teléfono. Si querés ahorrar '
                              'espacio, lo apagás en Ajustes › Personalizar › '
                              'Descargas en el teléfono.'
                        : 'Ojo con el espacio: una canción en FLAC puede pesar '
                              '30 MB o más. Por eso "Guardar en el '
                              'almacenamiento" está apagado y tus descargas se '
                              'quedan solo dentro de la app. Si querés que '
                              'también se guarden en tu teléfono, activalo aquí '
                              'abajo o en Ajustes › Personalizar › Descargas '
                              'en el teléfono.',
                  ),
              ],
            ),
          ),
        ),
        actions: [
          if (phone && !saving)
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Guardar en mi teléfono'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Entendido'),
          ),
        ],
      );
    },
  );
  if (activate == true) {
    await exporter.setEnabled(true);
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          'Listo: tus descargas también se van a guardar en '
          '${exporter.friendlyFolder}.',
        ),
        action: SnackBarAction(
          label: 'Ajustes',
          onPressed: () => unawaited(openGhostPersonalizePage(context)),
        ),
      ),
    );
  }
}
