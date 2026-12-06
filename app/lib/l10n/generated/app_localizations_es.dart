// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get navHome => 'Inicio';

  @override
  String get navLive => 'TV en directo';

  @override
  String get navSearch => 'Buscar';

  @override
  String get navSettings => 'Ajustes';

  @override
  String get homeContinue => 'Seguir viendo';

  @override
  String homeEpisodeNumber(int season, int number) {
    return 'T$season E$number';
  }

  @override
  String get homeUpNext => 'A continuación';

  @override
  String get homeSeries => 'Series populares';

  @override
  String get homeMovies => 'Películas populares';

  @override
  String get homePlay => 'Reproducir';

  @override
  String get homeOpen => 'Abrir';

  @override
  String get emptyTitle => 'Añade tu primera lista';

  @override
  String get emptyBody =>
      'Basta una dirección M3U o una cuenta Xtream para encontrar tus canales, películas y series.';

  @override
  String get emptyCatalogTitle => 'Esta lista aún está vacía';

  @override
  String get emptyCatalogBody =>
      'Actualízala desde Ajustes para cargar su contenido.';

  @override
  String get actionAddPlaylist => 'Añadir una lista';

  @override
  String get actionOpenSettings => 'Abrir Ajustes';

  @override
  String get loading => 'Cargando';

  @override
  String get loadErrorTitle => 'No se pudo cargar el contenido';

  @override
  String get actionRetry => 'Reintentar';

  @override
  String get actionBack => 'Volver';

  @override
  String get liveChooseCountry => 'Elige un país';

  @override
  String get liveUnknownCountry => 'Otros';

  @override
  String get liveAllChannels => 'Todos los canales';

  @override
  String get liveGeneralChannels => 'General';

  @override
  String get liveNoChannels => 'No hay canales en este grupo';

  @override
  String get liveChooseStream => 'Elige una emisión';

  @override
  String liveStreamDefault(int number) {
    return 'Emisión $number';
  }

  @override
  String get searchPrompt => 'Busca una película o una serie';

  @override
  String get searchTrending => 'Tendencias';

  @override
  String get searchResults => 'Resultados';

  @override
  String searchNoResult(String query) {
    return 'Sin resultados para «$query»';
  }

  @override
  String get detailChooseVersion => 'Elige una versión';

  @override
  String detailSeason(int number) {
    return 'Temporada $number';
  }

  @override
  String detailEpisode(int number) {
    return 'Episodio $number';
  }

  @override
  String get detailNoEpisodes =>
      'No hay episodios disponibles para esta versión';

  @override
  String get detailNoDescription => 'No hay descripción disponible';

  @override
  String get searchSearching => 'Buscando…';

  @override
  String get menuOpenPage => 'Ver la ficha';

  @override
  String get menuChooseVersion => 'Elegir la versión';

  @override
  String get menuMarkWatched => 'Marcar como visto';

  @override
  String get menuMarkUnwatched => 'Marcar como no visto';

  @override
  String get menuMarkWatchedUpTo => 'Marcar vistos hasta aquí';

  @override
  String get menuMarkSeasonWatched => 'Marcar temporada como vista';

  @override
  String get menuMarkSeasonUnwatched => 'Marcar temporada como no vista';

  @override
  String get menuAddFavorite => 'Añadir a favoritos';

  @override
  String get menuRemoveFavorite => 'Quitar de favoritos';

  @override
  String get homeFavorites => 'Favoritos';

  @override
  String detailSeasonCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count temporadas',
      one: '1 temporada',
    );
    return '$_temp0';
  }

  @override
  String get detailRunning => 'En emisión';

  @override
  String get detailUpcoming => 'Próximos episodios';

  @override
  String detailUpcomingEpisode(int season, int number, String title) {
    return 'T$season E$number, $title';
  }

  @override
  String get detailUntitled => 'Título no anunciado';

  @override
  String get detailWatched => 'Visto';

  @override
  String get detailLate => 'Retraso en el IPTV';

  @override
  String get detailUpcomingNote =>
      'Fechas de estreno en el país de origen, según TVmaze. El episodio llega a tu proveedor un poco más tarde.';

  @override
  String detailRuntimeMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String detailRuntimeHours(int hours, String minutes) {
    return '$hours h $minutes min';
  }

  @override
  String detailResumeEpisode(int season, int episode) {
    return 'Temporada $season, episodio $episode';
  }

  @override
  String get detailResume => 'Reanudar';

  @override
  String get detailPlay => 'Reproducir';

  @override
  String get detailPlayFromStart => 'Reproducir desde el principio';

  @override
  String get playerFailedTitle => 'No se puede reproducir esta emisión';

  @override
  String get playerFailedBody =>
      'Puede que esté desconectada. Reinténtalo o elige otra emisión.';

  @override
  String get playerPlay => 'Reproducir';

  @override
  String get playerPause => 'Pausa';

  @override
  String get playerAudio => 'Audio';

  @override
  String get playerSubtitles => 'Subtítulos';

  @override
  String get playerSubtitlesOff => 'Desactivar';

  @override
  String playerTrack(int number) {
    return 'Pista $number';
  }

  @override
  String get playerLive => 'En directo';

  @override
  String get settingsTitle => 'Ajustes';

  @override
  String get settingsGroupSeries => 'Agrupar versiones de series';

  @override
  String get settingsGroupChannels => 'Agrupar calidades de canales';

  @override
  String get settingsGroupMovies => 'Agrupar las versiones de las películas';

  @override
  String get settingsPerformance => 'Modo rendimiento';

  @override
  String settingsPerformanceAuto(String state) {
    return 'Automático ($state)';
  }

  @override
  String get settingsDelay => 'Retraso de canales en directo';

  @override
  String settingsDelayValue(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds s',
      zero: 'Ninguno',
    );
    return '$_temp0';
  }

  @override
  String get settingsTrendCountry => 'País de las tendencias';

  @override
  String settingsTrendCountryAuto(String country) {
    return 'Automático ($country)';
  }

  @override
  String get settingsLanguage => 'Idioma de la aplicación';

  @override
  String get settingsPlaylists => 'Listas';

  @override
  String get settingsDailySync => 'Sincronizar cada día';

  @override
  String updateAvailable(String version) {
    return 'Versión $version disponible';
  }

  @override
  String get updateInstall => 'Actualizar';

  @override
  String get updateNotes => 'Notas de la versión';

  @override
  String get updateDismiss => 'Cerrar';

  @override
  String updateDownloading(int percent) {
    return 'Descargando: $percent %';
  }

  @override
  String get updatePermission =>
      'Permite que Aero IPTV instale aplicaciones y vuelve a intentarlo.';

  @override
  String get updateFailed => 'La actualización ha fallado.';

  @override
  String updateNotesTitle(String version) {
    return 'Novedades de la versión $version';
  }

  @override
  String get settingsBetaUpdates => 'Actualizaciones beta';

  @override
  String get settingsDiagnosticLog => 'Registro de diagnóstico';

  @override
  String settingsPlaylistCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count listas',
      one: '1 lista',
      zero: 'Ninguna',
    );
    return '$_temp0';
  }

  @override
  String get settingsOn => 'Activado';

  @override
  String get settingsOff => 'Desactivado';

  @override
  String get settingsAttribution =>
      'Este producto utiliza la API de TMDB, pero no está avalado ni certificado por TMDB.';

  @override
  String get playlistsTitle => 'Listas';

  @override
  String get playlistNew => 'Nueva lista';

  @override
  String get playlistEdit => 'Editar la lista';

  @override
  String get playlistName => 'Nombre';

  @override
  String get playlistType => 'Tipo';

  @override
  String get playlistUrl => 'Dirección de la lista';

  @override
  String get playlistEpgUrl => 'Dirección de la guía XMLTV (opcional)';

  @override
  String get playlistServer => 'Dirección del servidor';

  @override
  String get playlistUsername => 'Usuario';

  @override
  String get playlistPassword => 'Contraseña';

  @override
  String get playlistCountry => 'País predeterminado';

  @override
  String get playlistCountryNone => 'Ninguno';

  @override
  String get playlistEmptyField => 'Sin definir';

  @override
  String get playlistSave => 'Guardar';

  @override
  String get playlistRefresh => 'Actualizar';

  @override
  String get playlistActivate => 'Usar esta lista';

  @override
  String get playlistActive => 'En uso';

  @override
  String get playlistDelete => 'Eliminar';

  @override
  String playlistDeleteConfirm(String name) {
    return '¿Eliminar «$name»?';
  }

  @override
  String get playlistMissingFields =>
      'Indica el nombre y la dirección antes de guardar.';

  @override
  String get playlistSaveFailedTitle => 'No se ha podido guardar';

  @override
  String get playlistSynced => 'Actualizada';

  @override
  String get playlistNotSynced => 'Nunca actualizada';

  @override
  String importRunning(int count) {
    return 'Actualizando: $count elementos';
  }

  @override
  String get importDone => 'Actualización completada';

  @override
  String get importEpgFailed =>
      'Actualización completada, sin la guía de programas';

  @override
  String get importAuthFailed =>
      'Credenciales rechazadas. Compruébalas y reinténtalo.';

  @override
  String importAuthRejected(int code) {
    return 'El servidor ha rechazado el acceso (código $code). Comprueba el usuario, la contraseña y la dirección.';
  }

  @override
  String importServerFailed(int code) {
    return 'El servidor ha devuelto un error (código $code). Reinténtalo más tarde o prueba otra dirección.';
  }

  @override
  String get importNetworkFailed =>
      'Servidor inaccesible. Comprueba la dirección y reinténtalo.';

  @override
  String get importFormatFailed =>
      'El contenido recibido no es una lista válida.';

  @override
  String get importSecureFailed =>
      'Se ha rechazado la conexión segura (https) con el servidor. Compruebe la fecha y la hora del dispositivo y vuelva a intentarlo.';

  @override
  String importLastStep(String step) {
    return 'Último paso: $step';
  }

  @override
  String importVaultFailed(String cause) {
    return 'El almacén cifrado del dispositivo no funciona (error $cause): las credenciales de la lista no se han podido guardar ni recuperar.';
  }

  @override
  String importErrorDetail(String detail) {
    return 'Detalle: $detail';
  }

  @override
  String importUnrefined(String steps) {
    return 'Actualización terminada, sin: $steps.';
  }

  @override
  String get importRefineHomonyms =>
      'la separación de series con el mismo título';

  @override
  String get importRefineVersions => 'la agrupación de versiones';

  @override
  String get importRefineSearch => 'el índice de búsqueda';

  @override
  String get importStorageFull =>
      'El dispositivo no tiene espacio suficiente para guardar el catálogo. Libere espacio de almacenamiento y vuelva a intentarlo.';

  @override
  String importStorageFailed(int code) {
    return 'El dispositivo no ha podido guardar el catálogo (error SQLite $code). Vuelva a intentarlo. Si el error se repite, comuníquelo con este código.';
  }

  @override
  String importUnexpected(String kind) {
    return 'La importación se ha detenido por un error inesperado ($kind). Vuelva a intentarlo. Si el error se repite, comuníquelo con este nombre.';
  }

  @override
  String get importConnecting => 'Conectando con el servidor…';

  @override
  String importReceivingChannels(int count) {
    return 'Recibiendo canales: $count elementos recibidos';
  }

  @override
  String importReceivingMovies(int count) {
    return 'Recibiendo películas: $count elementos recibidos';
  }

  @override
  String importReceivingSeries(int count) {
    return 'Recibiendo series: $count elementos recibidos';
  }

  @override
  String get importIndexing => 'Preparando el catálogo…';

  @override
  String get importGuide =>
      'Catálogo listo. Recibiendo la guía de programación…';

  @override
  String importPartial(String sections) {
    return 'Actualización incompleta. No recibido: $sections.';
  }

  @override
  String get importSectionChannels => 'canales';

  @override
  String get importSectionMovies => 'películas';

  @override
  String get importSectionSeries => 'series';

  @override
  String get importFailedTitle => 'La actualización ha fallado';

  @override
  String get entryConfirm => 'Confirmar';

  @override
  String get entryShow => 'Mostrar';

  @override
  String get entryHide => 'Ocultar';

  @override
  String get entryCancel => 'Cancelar';

  @override
  String get confirmDelete => 'Eliminar';

  @override
  String get confirmKeep => 'Conservar';

  @override
  String get homeResume => 'Reanudar';

  @override
  String get homeRestart => 'Empezar de nuevo';

  @override
  String get homeRemoveContinue => 'Quitar de Seguir viendo';

  @override
  String get playerVersion => 'Versión';

  @override
  String get playerEpisodes => 'Episodios';

  @override
  String get playerNowPlaying => 'Reproduciendo';

  @override
  String get playerExternal => 'Reproductor externo';

  @override
  String get subtitleSyncing => 'Sincronizando subtítulos…';

  @override
  String get subtitleSyncFailed =>
      'No se pudo sincronizar automáticamente. Pruebe Subtítulos › Sincronizar de oído.';

  @override
  String subtitleAutoSynced(String offset) {
    return 'Subtítulos sincronizados automáticamente ($offset)';
  }

  @override
  String subtitleSyncReportTrack(String offset) {
    return 'Última sincronización automática: $offset, con la pista de texto del flujo.';
  }

  @override
  String subtitleSyncReportVoice(
    String offset,
    String excerpts,
    String seconds,
  ) {
    return 'Última sincronización automática: $offset, con las voces ($excerpts, $seconds s de cálculo).';
  }

  @override
  String subtitleSyncReportFailed(
    String reason,
    String excerpts,
    String seconds,
  ) {
    return 'No se pudo sincronizar con las voces: $reason ($excerpts, $seconds s de cálculo).';
  }

  @override
  String subtitleSyncExcerpts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fragmentos escuchados',
      one: '1 fragmento escuchado',
    );
    return '$_temp0';
  }

  @override
  String get subtitleSyncReasonUnsupported =>
      'este flujo no permite escuchar su sonido';

  @override
  String get subtitleSyncReasonNoDecoder => 'falta el decodificador de audio';

  @override
  String get subtitleSyncReasonNotBuffered =>
      'no hay suficiente sonido en memoria';

  @override
  String get subtitleSyncReasonUndecodable => 'sonido ilegible';

  @override
  String get subtitleSyncReasonNoSpeech => 'no hay suficientes diálogos';

  @override
  String get subtitleSyncByEar => 'Sincronizar de oído';

  @override
  String get subtitleEarHint => 'Pulse OK en cuanto oiga esta frase.';

  @override
  String get subtitleEarArrows => 'Las flechas ← y → eligen otra frase.';

  @override
  String get subtitleEarHeard => 'La oigo';

  @override
  String subtitleEarApplied(String offset) {
    return 'Subtítulos desplazados $offset';
  }

  @override
  String get subtitleEarNoCue => 'No quedan frases en estos subtítulos.';

  @override
  String get playerSubtitlesSearch => 'Buscar subtítulos';

  @override
  String get playerSubtitlesDelay => 'Desfase de subtítulos';

  @override
  String get subtitleSearchTitleField => 'Título';

  @override
  String get subtitleSearchLanguage => 'Idioma';

  @override
  String get subtitleSearchButton => 'Buscar';

  @override
  String get subtitleSearchBusy => 'Buscando subtítulos';

  @override
  String get subtitleSearchEmpty =>
      'No se encontraron subtítulos. Pruebe otro título, como el original, u otro idioma.';

  @override
  String get subtitleSearchUnavailable =>
      'Las bases de subtítulos no responden. Vuelva a intentarlo en unos minutos.';

  @override
  String get subtitleSearchLimit =>
      'Se alcanzó el límite de descargas. Vuelva a intentarlo más tarde.';

  @override
  String get subtitleSearchDownloadFailed =>
      'No se pudieron descargar estos subtítulos. Elija otros.';

  @override
  String get subtitleSearchSameRate => 'Misma cadencia que el vídeo';

  @override
  String get subtitleSearchHearingImpaired => 'Para sordos';

  @override
  String get subtitleSearchQuota =>
      'Cuota de DeepL alcanzada: elija mejor subtítulos para descargar.';

  @override
  String get subtitleSearchTranslateFailed =>
      'La traducción falló: elija mejor subtítulos para descargar.';

  @override
  String get subtitleDelayHint =>
      'Adelante o atrase los subtítulos si no coinciden con las voces.';

  @override
  String get subtitleDelayEarlier => 'Antes';

  @override
  String get subtitleDelayLater => 'Después';

  @override
  String get subtitleDelayDone => 'Listo';

  @override
  String get playerExternalMissing =>
      'No se ha encontrado ningún reproductor externo. Instala VLC o mpv.';

  @override
  String get playerNoOtherVersion => 'No hay otra versión disponible';

  @override
  String get playerVersionMissing => 'Este episodio no está en esa versión';

  @override
  String playerEndsAt(String time) {
    return 'Termina a las $time';
  }

  @override
  String get playerFullscreen => 'Pantalla completa';

  @override
  String get playerExitFullscreen => 'Salir de pantalla completa';

  @override
  String get playerMono => 'mono';

  @override
  String get playerStereo => 'estéreo';

  @override
  String get playerSubtitlesTranslate => 'Traducir los subtítulos';

  @override
  String get playerSubtitlesLoaded => 'Subtítulos cargados';

  @override
  String get playerSubtitlesNotFound => 'Esta fuente no contiene subtítulos';

  @override
  String get playerSubtitlesFailed =>
      'No se han podido traducir los subtítulos';

  @override
  String get settingsSubtitleAppearance => 'Aspecto de los subtítulos';

  @override
  String get subtitlePreview => 'Vista previa';

  @override
  String get subtitleSample => 'Subimos antes de la tormenta.';

  @override
  String get subtitleSize => 'Tamaño';

  @override
  String get subtitleFont => 'Fuente';

  @override
  String get subtitleColor => 'Color del texto';

  @override
  String get subtitleEdge => 'Contorno';

  @override
  String get subtitleBackground => 'Fondo';

  @override
  String get subtitleBackgroundOpacity => 'Opacidad del fondo';

  @override
  String get subtitlePosition => 'Posición';

  @override
  String get subtitleReset => 'Restablecer los ajustes originales';

  @override
  String get subtitleSizeSmall => 'Pequeño';

  @override
  String get subtitleSizeMedium => 'Mediano';

  @override
  String get subtitleSizeLarge => 'Grande';

  @override
  String get subtitleSizeExtraLarge => 'Muy grande';

  @override
  String get subtitleFontStandard => 'Estándar';

  @override
  String get subtitleFontBold => 'Negrita';

  @override
  String get subtitleFontSerif => 'Con serifa';

  @override
  String get subtitleFontMonospace => 'Monoespaciada';

  @override
  String get subtitleColorWhite => 'Blanco';

  @override
  String get subtitleColorYellow => 'Amarillo';

  @override
  String get subtitleColorCyan => 'Cian';

  @override
  String get subtitleColorGreen => 'Verde';

  @override
  String get subtitleEdgeNone => 'Ninguno';

  @override
  String get subtitleEdgeOutline => 'Contorno negro';

  @override
  String get subtitleEdgeShadow => 'Sombra';

  @override
  String get subtitleBackgroundNone => 'Ninguno';

  @override
  String get subtitleBackgroundBlack => 'Negro';

  @override
  String get subtitleBackgroundGrey => 'Gris';

  @override
  String get subtitleBackgroundNavy => 'Azul marino';

  @override
  String subtitleOpacityValue(int percent) {
    return '$percent %';
  }

  @override
  String get subtitlePositionBottom => 'Abajo';

  @override
  String get subtitlePositionRaised => 'Un poco más arriba';

  @override
  String get subtitlePositionHigher => 'Más arriba';

  @override
  String get subtitlePositionTop => 'Arriba';

  @override
  String get settingsDeepL => 'Clave de DeepL (subtítulos traducidos)';

  @override
  String get settingsKeySet => 'Configurada';

  @override
  String get settingsKeyUnset => 'Sin configurar';

  @override
  String get settingsKeyReplace => 'Sustituir la clave';

  @override
  String get settingsKeyRemove => 'Eliminar la clave';

  @override
  String get versionSubtitled => 'subtitulado';

  @override
  String get versionDubbed => 'doblado';

  @override
  String get homeInfo => 'Información';

  @override
  String get homeNoOverview => 'No hay descripción disponible.';

  @override
  String get settingsKeyGet => 'Obtener una clave';

  @override
  String settingsKeyScan(String service) {
    return 'Escanee este código con su teléfono para abrir la página de $service y después introduzca su clave aquí.';
  }

  @override
  String playerServerAnswer(String answer) {
    return 'Respuesta del servidor: $answer';
  }

  @override
  String get playerServerSilent => 'El servidor no responde a este flujo.';

  @override
  String get playerConnectionsFullTitle => 'Todas sus conexiones están en uso';

  @override
  String get playerConnectionsFullBody =>
      'Su suscripción limita las reproducciones simultáneas. Detenga la reproducción en sus otros dispositivos o aplicaciones e inténtelo de nuevo.';

  @override
  String get playerConnecting => 'Conexión ocupada, reintentando...';

  @override
  String get playerClose => 'Salir de la reproducción';

  @override
  String get playerSkipIntro => 'Saltar intro';

  @override
  String get playerNextEpisode => 'Siguiente episodio';

  @override
  String get playerSubtitlesLanguage => 'Traducir los subtítulos a';

  @override
  String get playerSubtitlesImagesOnly =>
      'Los subtítulos de esta fuente son imágenes y no se pueden traducir';

  @override
  String tutorialStep(int step, int count) {
    return 'Paso $step de $count';
  }

  @override
  String get tutorialSkip => 'Omitir';

  @override
  String get tutorialPrevious => 'Anterior';

  @override
  String get tutorialNext => 'Siguiente';

  @override
  String get tutorialFinish => 'Terminar';

  @override
  String get tutorialWelcomeTitle => 'Te damos la bienvenida a Aero IPTV';

  @override
  String get tutorialWelcomeBody =>
      'Unos pasos para dejarlo todo listo y conocer la aplicación. Puedes omitir este tutorial en cualquier momento y volver a verlo desde Ajustes.';

  @override
  String get tutorialChangeLanguage => 'Cambiar el idioma';

  @override
  String get tutorialPlaylistTitle => 'Añade tu lista';

  @override
  String get tutorialPlaylistBody =>
      'Aero IPTV reproduce tu suscripción: una dirección M3U o los datos de acceso Xtream Codes de tu proveedor. Se guardan cifrados en este dispositivo y solo se envían a tu proveedor.';

  @override
  String get tutorialPerformanceTitle => 'Modo rendimiento';

  @override
  String get tutorialPerformanceBody =>
      'Quita los efectos de cristal y reflejos para que la navegación siga fluida en un dispositivo pequeño, como un Fire TV Stick.';

  @override
  String get tutorialPerformanceSmall =>
      'Este dispositivo tiene poca memoria: se recomienda el modo rendimiento.';

  @override
  String get tutorialPerformanceLarge =>
      'Este dispositivo tiene memoria suficiente para mantener los efectos.';

  @override
  String get tutorialPerformanceOn => 'Activar el modo rendimiento';

  @override
  String get tutorialPerformanceOff => 'Desactivar el modo rendimiento';

  @override
  String get tutorialControlsTitle => 'Mando, ratón o teclado';

  @override
  String get tutorialControlsBody =>
      'Flechas para moverte, OK para abrir o reproducir, Atrás para volver.\nUna pulsación larga en OK, o la tecla Menú, abre el menú de una película, una serie o un episodio.\nCon el ratón: clic para abrir, clic derecho para el menú. Con el teclado: flechas, Intro y Esc.';

  @override
  String get tutorialHomeTitle => 'La pantalla de inicio';

  @override
  String get tutorialHomeBody =>
      '«Seguir viendo» retoma donde lo dejaste, en cualquier versión.\nTus favoritos tienen su propia fila: añádelos desde el menú de un título.\nLas series y películas populares siguen las tendencias de tu país.';

  @override
  String get tutorialDetailsTitle => 'Fichas y versiones';

  @override
  String get tutorialDetailsBody =>
      'Una película o una serie suele existir en varios idiomas y calidades: su ficha las reúne, y el botón Versión pasa de una a otra. Tu progreso vale para todas.\nLa ficha de una serie muestra sus temporadas, los episodios vistos y los próximos.';

  @override
  String get tutorialLiveTitle => 'Canales en directo';

  @override
  String get tutorialLiveBody =>
      'Los canales se ordenan por país, con el programa actual. Un canal ofrecido en varias calidades aparece una sola vez.\nSi un canal se entrecorta, añade un retraso en Ajustes.';

  @override
  String get tutorialPlayerTitle => 'Reproductor y subtítulos';

  @override
  String get tutorialPlayerBody =>
      'OK muestra los controles: audio, subtítulos, versión y episodios.\nLos subtítulos vienen del vídeo. Con una clave gratuita de DeepL, opcional, se traducen a tu idioma mientras ves.';

  @override
  String get tutorialAddKey => 'Añadir una clave de DeepL';

  @override
  String get tutorialSyncTitle => 'Sincronización y actualizaciones';

  @override
  String get tutorialSyncBody =>
      'Tu lista se actualiza cada día, nunca durante la reproducción.\nCuando sale una nueva versión de Aero IPTV, un aviso te lo indica.\nTodos estos ajustes, y este tutorial, están en Ajustes.';

  @override
  String get settingsTutorial => 'Volver a ver el tutorial';

  @override
  String homeNextEpisodeIn(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Próximo episodio en $days días',
      one: 'Próximo episodio mañana',
      zero: 'Próximo episodio hoy',
    );
    return '$_temp0';
  }

  @override
  String homeNextEpisodeOn(String date) {
    return 'Próximo episodio el $date';
  }

  @override
  String get homeNextEpisodeAired => 'Episodio emitido, pronto en la lista';

  @override
  String get settingsCategoryPlaylist => 'Lista';

  @override
  String get settingsCategoryCatalog => 'Catálogo';

  @override
  String get settingsCategoryPlayback => 'Reproducción';

  @override
  String get settingsCategorySubtitles => 'Subtítulos';

  @override
  String get settingsCategoryAppearance => 'Apariencia';

  @override
  String get settingsCategoryUpdates => 'Actualizaciones';

  @override
  String get settingsCategoryAbout => 'Acerca de';

  @override
  String get settingsLastSync => 'Última sincronización';

  @override
  String get settingsLastSyncNever => 'Nunca';

  @override
  String settingsLastSyncValue(String date, String duration) {
    return '$date, $duration';
  }

  @override
  String syncDurationSeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String syncDurationMinutes(int minutes, int seconds) {
    return '$minutes min $seconds s';
  }

  @override
  String get syncReportFull => 'importación completa';

  @override
  String get syncReportChanges => 'solo cambios';

  @override
  String get syncReportTotal => 'Total';

  @override
  String syncReportCounts(int received, int changed) {
    final intl.NumberFormat receivedNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String receivedString = receivedNumberFormat.format(received);
    final intl.NumberFormat changedNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String changedString = changedNumberFormat.format(changed);

    return '$receivedString recibidos, $changedString modificados';
  }

  @override
  String syncReportProgrammes(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString programas';
  }

  @override
  String get syncPhaseConnection => 'Conexión';

  @override
  String get syncPhaseCatalog => 'Lista';

  @override
  String get syncPhaseLive => 'Canales';

  @override
  String get syncPhaseMovies => 'Películas';

  @override
  String get syncPhaseSeries => 'Series';

  @override
  String get syncPhaseRefinement => 'Ajustes finales';

  @override
  String get syncPhaseUpdate => 'Actualización del catálogo';

  @override
  String get syncPhaseGuide => 'Guía de programas';

  @override
  String get settingsVersion => 'Versión instalada';

  @override
  String get settingsVersionDev => 'Versión de desarrollo';

  @override
  String get settingsUpToDate => 'Aero IPTV está actualizado.';

  @override
  String get settingsUpdateCheckFailed =>
      'No se pudo comprobar. Inténtalo más tarde.';

  @override
  String get settingsReportProblem => 'Informar de un problema';

  @override
  String get settingsReportScan =>
      'Escanea este código para informar de un problema desde tu teléfono.';

  @override
  String get settingsLicenses => 'Licencias y fuentes';

  @override
  String get licensesFree =>
      'Aero IPTV es software libre, bajo la licencia GPL-3.0.';

  @override
  String get licensesTvMaze => 'Próximos episodios: TVmaze (CC BY-SA 4.0).';

  @override
  String get licensesSegments =>
      'Intros y créditos: TheIntroDB e IntroDB (ODbL).';

  @override
  String get licensesCharts =>
      'Tendencias sin clave de TMDB: listas públicas de Apple.';

  @override
  String get licensesSpeech =>
      'Sincronización por voz: detector de voz de WebRTC (BSD-3) y FFmpeg (LGPL).';

  @override
  String get actionClose => 'Cerrar';

  @override
  String detailEpisodeTitled(int number, String title) {
    return 'Episodio $number: $title';
  }
}
