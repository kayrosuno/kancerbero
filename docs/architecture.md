# Arquitectura

## Targets

| Target | Tipo | Responsabilidad |
|---|---|---|
| `KancerberoC` | static lib C | `dlopen` de NetworkStatistics, tabla de fuentes, parsers de libproc y sysctl |
| `KancerberoCore` | static lib Swift | Modelos, wire codec, collectors, contabilidad, capacidades y diagnóstico |
| `KancerberoDaemon` | tool | `NSXPCListener` en `uno.kayros.kancerbero.daemon.service`, recolección y push |
| `Kancerbero` | app | SwiftUI, inspector, cliente XPC y modo local |
| `KancerberoProbe` | tool | Diagnóstico y comparación con herramientas del sistema |
| `KancerberoFilterContract` | static lib Swift | Contrato Codable y protocolos XPC compartidos por app y filtro |
| `KancerberoFilter` | system extension | `NEFilterDataProvider`: flujos, estadísticas y allow/deny por proceso |

## UI

- `RootView`: `NavigationSplitView` con `columnVisibility`; sidebar colapsable con
  `SidebarCommands()` y el toggle nativo de la toolbar. La visibilidad (desplegada o `.detailOnly`)
  persiste en `UserDefaults` (`mainSidebarCollapsed`) y se restaura al reabrir la ventana principal;
  `--sidebar-collapsed` y las ejecuciones de captura no escriben esa preferencia. La columna tiene ancho fijo
  (`KBTheme.sidebarWidth`), y el mínimo de la ventana se deriva de la visibilidad: 1340 pt con la
  sidebar y 1088 pt cuando está oculta (`.detailOnly`), de modo que al redimensionar la sidebar
  nunca se recorta y, al ocultarla, el contenido aprovecha el espacio liberado.
- El título es el nativo de la app (texto). Con la sidebar oculta (`.detailOnly`), un
  `ToolbarItemGroup(.primaryAction)` inserta `SidebarSectionsChipBar` (con el fondo compartido del
  toolbar oculto en macOS 26+): 7 chips con el estilo de `PillTabBar`, dentro de una cápsula
  `.quaternary` con borde. Solo la sección activa muestra icono y título sobre el degradado de su
  `tint` (con `matchedGeometryEffect` y sombra); las demás son píldoras solo con icono. El
  selector se elimina por completo al expandir la sidebar y usa la misma transacción de selección
  que el sidebar. La rama para macOS anteriores usa el mismo chip bar sin el modificador de fondo
  compartido.
- Gráficos temporales: todos usan un paso X fijo por slot (`ancho / (ventana - 1)`) con la muestra
  más reciente a la izquierda y la ventana completa de 60 muestras (120 en Traffic y Disk); así el
  contenido crece por slots en vez de estirarse con 2-3 muestras. Battery conserva su eje de 12 h
  y mapea cada muestra por su antigüedad real, sin anclar la primera al borde derecho.
- `SidebarView`: selección propia con `matchedGeometryEffect` para Networking / Disk / Daemons /
  CPU / Memory / Energy / Applications; cabecera con marca y estado live (punto + texto
  `live`/`paused`/`loading`/`unavailable` vía `LiveStatusView`), engranaje de Settings
  sobre el separador de estado y pie con fuente (daemon/local), privcheck y hora.
- `LiveStatus`/`LiveDot`: estado compartido (`live`, `paused`, `loading`, `unavailable`) con
  `LiveStatusText` para las cards (`Network statistics` y `Disk statistics` muestran solo el
  texto, sin punto) y `LiveStatusView` (punto + texto) para `SidebarView` y `StatusBar`. El
  `PulseRing` se dibuja en un `Canvas` estático (sin animación ni `TimelineView` periódico)
  centrado en su frame para quedar concéntrico con el punto relleno, con un aro suave y tenue.
- Cards de dashboard: `CardHighlight` (`.cardHighlight`/`.cardHighlightWash`) aplica el mismo
  resalte que Network statistics —material, lavado y borde degradados con el color de la tarjeta,
  y sombra/borde más intensos en hover— a las franjas de Networking (incluida Traffic), CPU,
  Memory, Energy y Disk I/O, a `PhysicalMemoryCard` y a las `SummaryCard` (Daemons y
  Disk → Analyzer), que además usan `isEmphasized` para conservar el borde y el relleno de
  selección. Activity y Traffic usan la variante sin borde para mantener su borde de foco. Las
  tarjetas sin acción desactivan la animación de hover (`animatesHover: false`). Las tablas y
  paneles mantienen `cardRadius` (16) y su superficie neutra.
- Tooltips y popovers: `KancerberoApp.init()` fija `NSInitialToolTipDelay` a 400 ms para los
  `.help` nativos. La ayuda de las cards usa `HoverHelpPopover` (aparece tras 400 ms de hover y se
  cierra al salir), igual que Daemons; `DelayedPopover` queda para el detalle al
  hacer clic. Ambos comparten `KBPreferences.helpDelayMilliseconds` (400). En las cards con
  detalle, el popover de ayuda se ancla al contenido del botón y se desactiva
  (`isEnabled: false`) mientras el detalle está abierto, de modo que solo hay un popover a la vez.
  Con la ayuda visible, un monitor local de `NSEvent.leftMouseDown` intercepta el clic sobre la
  card (un `NSPopover` transitorio se come ese primer clic), cierra el popover y ejecuta su acción
  (`onActivate`): alternar el filtro, fijar el foco o abrir el detalle con un solo clic. El clic se
  consume para que la acción ocurra exactamente una vez.
  `MirroredBarChart` y `RadialDiskMap` retrasan solo el texto del tooltip manteniendo inmediatos
  la línea y el resaltado del sector.
- `NetworkingView`: franja superior como un único `HStack` sin `ViewThatFits`: primero
  `NetworkStatisticsCard` fijo de 220 pt (tasas Upload arriba y Download debajo, en bits/s con
  pkt/s como subtítulo y, bajo un separador, totales acumulados de bytes y paquetes In/Out),
  después la
  columna `ActivityCard` (procesos con sockets, conexiones totales y conexiones activas dentro
  de la ventana configurada —10 s por defecto—, las dos últimas como filtro todas/activas; sus
  tres `MetricTile` usan `highlighted: true`, con lavado y borde degradados por color y hover, y
  mantienen check/borde reforzado al fijar el foco) +
  `ProtocolCard`, y por último `TrafficCard` con mínimo 260. Network siempre queda en la
  franja. `TrafficCard` recibe las tasas y usa
  `TrafficModeSelector` (glass en macOS 26+, `Picker` segmentado nativo en versiones anteriores)
  a la derecha de una cabecera en una línea con el título y la leyenda de **Upload** y
  **Download** (punto de color, etiqueta y tasa en las unidades del modo activo). Cada entrada
  de la leyenda alterna el foco de su dirección al pulsarla. `TrafficChart` dibuja, vía
  `MirroredBarChart`, un ecualizador espejado de barras sólidas —upload arriba, download abajo—
  coloreadas con la escala de calor según su magnitud; escala compartida ajustada al mayor valor
  visible, cuadrícula, niveles y eje temporal; ventana de 120 muestras en slots fijos
  empaquetados desde la izquierda (dato más reciente en `now`, eje nominal 120 × intervalo).
  Al pasar el ratón, una línea vertical marca la muestra bajo el cursor y un tooltip muestra su
  antigüedad y sus tasas de upload y download.
  `KBTheme.rateHeat` colorea los valores de tasa de los cards de estadísticas según su magnitud.
  Debajo, `PillTabBar` y las tablas (`NetworkingTables.swift`). `NetworkingUIState` guarda, por un
  lado, los filtros de Connections —`transports: Set<NetworkingTransport>`, `ipVersions:
  Set<NetworkingIPVersion>` y `connectionStates: Set<NetworkingConnectionState>`— y, por otro,
  los de Processes —`processDomains: Set<ProcessDomain>` (AF_INET, AF_INET6, AF_UNIX, Other),
  `processProtocols: Set<ProcessProtocolCategory>` (TCP, UDP, ICMP, ICMPv6, SCTP, GRE, ESP, RAW,
  Other) y `processSocketTypes: Set<ProcessSocketType>` (stream, dgram, raw, seqpacket, other)—.
  Todos los valores están marcados por defecto, incluido `connectionStates.other`.
  `NetworkingProtocolFilter` combina transport/IP y `filteredSources` los
  aplica solo a Connections; `filteredProcessRows` recibe sus propios facetas
  (`domains:protocols:socketTypes:`) y es independiente de los de Connections. Esas facetas se
  cruzan sobre **la misma firma** `(AF_*, SOCK_*, IPPROTO)` del inventario libproc
  (`ProcessInventoryRow.socketSignatures`); un protocolo seleccionado exige familia AF_INET o
  AF_INET6. Sin firmas (daemon antiguo o proceso restringido) se usa el fallback agregado por
  badges y contadores. Los grupos
  viven en `NetworkingFilterBar`, una barra a todo el ancho entre `PillTabBar` y la tarjeta de la
  tabla (la tarjeta conserva el título, la búsqueda y el botón Inspect junto a ella, y el
  contador de filas a la derecha), y se dibujan con
  `CheckboxFilterGroup` (nativo `.toggleStyle(.checkbox)`) dentro de una cápsula neutra: todo
  marcado equivale a sin filtro, desmarcar excluye y un grupo vacío no coincide con ninguna fila.
  El filtro de estados se divide en **TCP State** (Established, Listening, Connecting, Closing) y
  **Other** en su propia cápsula (solo el checkbox). `NetworkingConnectionState.category(for:)`
  clasifica el `tcpState` crudo de NStat; `.other` agrupa solo estados TCP no clasificados,
  mientras que las filas sin estado (UDP) pasan el filtro de estados y las controla Transport
  (desmarcar Other no las oculta). La tabla de Interfaces tiene
  búsqueda propia (`interfaceSearch`, por nombre, tipo, estado, MAC o IP) y ordena por todas sus
  columnas, incluidas MAC, IPv4, IPv6 y RX/TX bit/s mediante la fila derivada `InterfaceRow`
  (`interfaceSortOrder`). `InterfaceCollector` obtiene la MAC y las direcciones IPv4/IPv6 con
  `getifaddrs()` y las guarda en los campos opcionales de `KBInterfaceInfo` (`macAddress`,
  `ipv4Addresses`, `ipv6Addresses`); las interfaces sin dato muestran `—`. La pestaña **Routes**
  (`RoutesView`, `RouteTableModel`) lee la tabla de enrutamiento con
  `RouteTableCollector` (`sysctl {CTL_NET, PF_ROUTE, 0, 0, NET_RT_DUMP, 0}`), que decodifica los
  `rt_msghdr2` y sus sockaddr (netmask compacta, IPv6 con scope embebido) y muestra Destination,
  Gateway, Flags, Interface, Family, Use, Refs, MTU y Expire; se refresca cada 5 s mientras está
  visible, con búsqueda y ordenación propias (`RoutesUIState`) y botón Refresh. Incluye el toggle
  **Resolve names** (comparte `ui.networking.resolveNames` con Connections/Filter), que resuelve
  inversamente Destination y Gateway con `AppModel.requestHostNames` y muestra el hostname
  manteniendo el prefijo `/NN` y la IP original en el tooltip. En `KancerberoProbe`
  se añadió `routes` para comparar con `netstat -rn`. En Processes, el fallback sin
  firmas usa los `tags`/`socketTypes` agregados y `otherProtocols` para aproximar la
  combinación. La tabla de Processes añade
  `Filter processes` en su cabecera, reutilizando `KBProcessInfo.matchesSearch` (nombre, ruta,
  PID o usuario). Connections ordena por cualquier columna (`Table` + `KeyPathComparator`) y
  muestra Process, PID, Local, Remote, Proto, State, RX, TX, Rate e Iface; los flujos UDP
  muestran `Datagram` en State porque no tienen estado TCP.
  Local/Remote usan un comparador numérico de endpoints y el criterio se guarda en
  `connectionSortOrder` dentro de `NetworkingUIState`. La tabla de Processes usa
  `ProcessInventoryRow` (agregado de flujos NStat + inventario de sockets libproc) y ordena con
  `processSortOrder`. Las columnas **Domain** y **Protocols** reparten las etiquetas de la misma
  firma: Domain muestra las familias (`domainBadgeLabels`, con el `AF_*` completo en el tooltip) y
  Protocols solo los protocolos IP (`protocolLabels`: TCP/UDP/ICMP/ICMPv6/SCTP/GRE/ESP/RAW…); la
  columna **Type** (antes Sockets) mantiene el desglose stream/dgram/raw/seqpacket/other. El
  tooltip muestra una línea `AF_* · SOCK_* · IPPROTO_*` por firma. Sin firmas se usan los
  protocolos reales del inventario (`otherProtocols`, un bitset de IPPROTO que rellena
  `kb_classify_socket` y traduce `KBIPProtocol`) en `ProcessInventoryRow.rawProtocolLabels`, y el
  genérico OTHER con las familias reales (`otherFamilies`, bitset de AF traducido por
  `KBSocketFamily` con la tabla completa de `sys/socket.h`) y los providers NStat no TCP/UDP
  (`ProcessInventoryRow.otherProtocolLabels`); un flujo TCP/UDP sin familia 4/6 se etiqueta
  `TCP`/`UDP` (`ProcessInventoryBuilder.otherLabel`). Sin detalle (daemon antiguo, sockets
  restringidos) se mantienen RAW4/RAW6 y OTHER. El inspector de proceso aplica la misma
  clasificación por socket vía `KBSocketInfo.protocolLabel`. `ActivityCard` recibe flags separados por pestaña: Connections refleja sus
  filtros de protocolo/estado/búsqueda y Processes sus facetas (IP, protocolo, socket) y búsqueda.
  `ProtocolCard` sigue el foco con `filteredSources(focus, matching: ipOnly)` para los TCP/UDP y
  recibe el conjunto `ipVersions` de Connections (solo etiqueta una familia cuando queda aislada);
  a esos conteos añade los sockets UNIX del inventario libproc (`AppModel.unixSocketCount(for:)`,
  suma de `buckets.unix`), que NStat no reporta. Connections y Active acotan los UNIX con
  `filteredProcessRows(focus)`, el mismo conjunto que la tabla; Download/Upload, Processes y sin
  foco usan el total global de `processInventory`. `SocketSummaryCollector`
  enumera sockets por PID (TCP4/6, UDP4/6, UNIX, RAW4/6, OTHER y tipos stream/dgram/raw),
  deduplica FDs por `soi_so` dentro de cada PID y corre en `CollectionActor` cada ~30 s en
  background, sin bloquear NStat, y solo cuando la sección Networking está visible. El resultado viaja como campo **opcional**
  `socketInventory` en `KBCollectionSnapshot` (sin subir `schema`), por lo que también lo
  produce el daemon root. Sin root solo cubre el uid actual. Los historiales y
  `KBRates` siguen en bytes/s; la presentación usa `KBFormat.bitRate` y los totales acumulados
  `KBFormat.bytes`.
- `DiskView`: `PillTabBar` con Volumes / Analyzer / I/O y un selector `Decimal`/`Binary`
  (`GraphModeSelector` + `KBByteUnitSystem`) que cambia tamaños y velocidades de toda la sección.
  Decimal (por defecto) usa base 1000 con KB/MB/GB; Binary usa base 1024 con KiB/MiB/GiB. El
  valor vive en `UserDefaults` (`diskByteUnitSystem`) y `DiskView` lo propaga con
  `EnvironmentValues.byteUnitSystem`; fuera de Disk el valor por defecto es binario para no
  alterar CPU/Memory/Network. **Volumes** muestra una barra de pestañas,
  `DiskDeviceTabBar`, con una píldora por disco físico (raíz de `inventory.items`: icono,
  `disk0` en monoespaciado y el nombre del medio truncado; al pasar el ratón, un popover
  (`hoverHelpPopover`, 400 ms) muestra el nombre completo, el identificador, el medio y la
  capacidad, y un clic con el popover abierto selecciona la pestaña). La pestaña activa vive en
  `DiskUIState.volumesDiskID` y se conserva durante la sesión; al cambiarla se selecciona el disco
  si la selección actual está fuera de él, así los dos paneles siguen visibles. La barra va encima
  de todo, de modo que sobrevive a maximizar el árbol o el detalle, y se desplaza en horizontal
  (`scrollTo` a la pestaña activa) cuando hay muchos discos. Bajo la barra, una **cabecera común**
  (`DiskVolumesHeader`) ocupa todo el ancho del contenido, como la cabecera de la tabla: una banda
  rectangular con lavado cálido del tinte de Disk (`AppSection.disk.tint`, de más a menos hacia la
  derecha) y una línea inferior tenue. Muestra el nombre del disco activo seguido de los chips
  informativos, alineados a la izquierda, una sola vez: `Capacity` (resaltado), `Used`, `Free`,
  `Partitions`, `Containers` y `Volumes` (`DiskHeaderChip`); también queda fuera de los paneles,
  así que se ve al maximizar. Bajo la
  cabecera, el panel izquierdo es **un único árbol de disclosure** del disco activo: el disco
  físico es la fila raíz (nivel 0) y debajo, indentados 14 pt por nivel (máximo 5), van
  particiones, contenedores APFS, volúmenes y snapshots. El despliegue es un `+` / `−` de 14 pt
  superpuesto a la fila (no cambia la selección) y unas guías verticales tenues (1 pt al 8 % de
  tinta) marcan cada nivel para leer la dependencia. La fila raíz usa nombre 13 pt semibold y
  fondo propio; el resto, 12.5 pt. Sin selección el árbol ocupa todo el ancho; con selección, el
  divisor central es arrastrable y la proporción (`volumesSplitFraction`, por defecto 0.55) se
  conserva durante la sesión. Al seleccionar un ítem no se abre ninguna tercera tarjeta ni se
  desplaza la tabla. Cada tarjeta conserva una **tira fina de control** (solo iconos): maximizar
  y restaurar en el árbol, y maximizar/restaurar y cerrar el inspector en el detalle; al
  maximizar, la cabecera común y la tira del panel maximizado siguen visibles, y el estado vive en
  `DiskUIState` (`maximizedVolumesPanel`). Las columnas son `Name / Disk / Type / Size / Used / Free / Mounted /
  Mount`, con filas de una línea, cebra y selección por botón de fila; los títulos de Used, Free
  y Mounted van centrados y la celda Mount usa el mismo color de tinta que el resto. La cabecera
  dibuja separadores arrastrables para redimensionar cada columna (Name 110–400, Disk 62–150,
  Type 58–180, Size 44–100, Used/Free 44–110, Mounted 50–90 pt); por defecto Name 183, Disk 62,
  Type 90, Size/Used/Free 46, Mounted 50 y Mount mínimo 46, con spacing 5 y padding horizontal 6
  (tabla mínima ≈616 pt; por debajo aparece scroll horizontal). Los anchos viven en
  `DiskUIState.volumeColumnWidths` y Mount absorbe el espacio sobrante; el scroll vertical es
  único y la cabecera de columnas se desplaza con el contenido. `--volumes-focus` filtra las
  pestañas y muestra filas planas bajo la fila raíz, sin `+`/`−`.
  Disk muestra el `deviceIdentifier` de cada fila
  (`disk0`, `disk0s2`, `disk3s1`…); Type
  combina la etiqueta corta del tipo (Disk/Partition/Container/Volume/Snapshot) con el sistema de
  ficheros (`Volume APFS`, `Partition MS-DOS`) en vez de `DiskPalette.kindLabel`, cuyas etiquetas
  largas no caben. Mounted solo se calcula para volúmenes y snapshots (`mountPoint`); el resto
  muestra `—`. Usa
  `KBDiskItem.spaceUsage` para las celdas, `usageFraction` para la mini barra de Used y `—` en
  Free para volúmenes (libre compartido). Un inspector y `CapacityBar`; Analyzer muestra las
  tarjetas resumen (Scanned/Files/Folders/Denied) encima de la barra de ruta, en cuatro columnas
  fijas de 170 pt alineadas a la izquierda (no crecen al ampliar la ventana), y debajo los
  controles de escaneo, el progreso, `RadialDiskMap` y las tablas de contenidos y mayores
  archivos; I/O muestra el gráfico Data/Operations y la tabla de procesos por actividad de disco.
  En Analyzer las tarjetas filtran el contenido; en Volumes el detalle ya no repite el nombre ni
  los chips del disco (viven en la cabecera común): la tarjeta solo lleva la tira de control
  (maximizar y cerrar) y el gráfico, que mantiene el bloque Capacity/Free/Used del elemento
  seleccionado; el flag `--volumes-focus` permite filtrar la lista para capturas. Mount sobre un volumen APFS cifrado y bloqueado abre
  `VolumeUnlockSheet` (contraseña y «Remember this password in my keychain») en vez de montar, y
  `--unlock-item <device>` abre la hoja para capturas. Mount, Unmount y Eject muestran una hoja
  modal (`DiskOperationSheet`) que reúne progreso y resultado en el mismo sitio, sea cual sea la
  superficie o pestaña desde la que se lancen: mientras corre, spinner y el paso actual; al
  terminar bien, un check se cierra solo a los 1,5 s; si falla, el mensaje seleccionable espera a
  **Close**. Esta hoja sustituye la antigua franja inline de `DiskView`.
- `DaemonsView`: inventario launchd deduplicado por label (`DaemonDeduplicator`). Las tarjetas
  **Agents** y **Daemons** alternan el tipo dentro del conjunto, y **Running / Stopped / Disabled /
  Not loaded** alternan ese estado, con la misma semántica: se muestran las filas de los valores
  pulsados y apagar todos los de un grupo no coincide con ninguna fila. Las seis tarjetas usan una
  rejilla fija de seis columnas para caber en una fila y se quedan en su ancho máximo local
  (140 pt, `DaemonsView.cardMaxWidth`), alineadas a la izquierda: al ampliar la ventana el
  espacio libre queda a la derecha. Su ayuda usa `hoverHelpPopover` (el mismo modificador que el
  aviso DoH/DoT de DNS): el popover aparece tras 400 ms de hover y se mantiene mientras el
  ratón sigue encima. **Scope** y **Origin** son
  `CheckboxFilterGroup` (cápsulas con checkboxes, como NetworkingFilterBar). La búsqueda vive en
  la cabecera de la tarjeta sobre la tabla (patrón de `CPUProcessTable`), con el
  contador “N of M services” justo al lado del campo. La tabla es
  ordenable por cualquiera de sus columnas mediante claves no opcionales de `DaemonListEntry`
  (rangos enteros para los enums y centinelas para valores ausentes); el criterio vive en
  `DaemonsUIState.sortOrder` y, sin orden elegido, se conserva el del deduplicador.
- `CPUView`: dashboard tipo `htop`. Cuatro `SummaryCard` (CPU, load, tareas/hilos, memoria) con
  `Sparkline`; tarjeta de núcleos tipo muro ecualizador (`C1..CN`, `CoreLoadBars` sobre
  `AppModel.coreUsageHistory`, grupos Performance/Efficiency, uso y temperatura por core, y
  temperatura de paquete IOHID). Las cards CPU, GPU y Physical Memory reservan bajo el gráfico un
  `ChartTimeAxis` con `now` a la izquierda y el intervalo visible a la derecha (`-2m` con 2 s). Con
  ancho suficiente y ≤8 cores usa una fila de columnas con
  barritas; en ventanas estrechas o Macs con más cores cae a la rejilla de filas con medidores
  rectangulares. Uptime; tarjeta
  de memoria/swap con segmentos Active/Wired/Compressed/Cached/Free y `CapacityBar`; tabla de
  procesos `CPUProcessTable` (Command, PID, USER, PRI/NI, VIRT, RES, S/THR, CPU%, MEM%, TIME+,
  %GPU, GPU Time) ordenable, con búsqueda, selección persistida e inspector. `%GPU` y
  `GPU Time` se leen del IORegistry (`IOAccelerator > AppUsage > accumulatedGPUTime`) por PID,
  sin privilegios; `ProcessCPUTracker` calcula el delta sobre la ventana. `CPUProcessRow` añade claves de
  orden no opcionales para que los procesos sin task info queden al final. SwiftUI limita el
  `TableColumnBuilder` a 10 columnas, así que PRI/NI y S/THR se muestran combinadas.
- `ProcessCollector`/`kb_process_list`: enumera con `sysctl(KERN_PROC_ALL)` (incluye PID 0 y
  procesos sin task info), enriquece con `PROC_PIDTASKALLINFO` y `rusage_info_v6` y nunca descarta
  un proceso por falta de permisos. Además del task info copia `pgid` (de `kinfo_proc`, disponible
  incluso en la ruta metadata), `pti_pageins`, `ri_phys_footprint` y los contadores de eventos
  `pti_syscalls_mach`, `pti_syscalls_unix`, `pti_messages_sent/received`, `pti_csw` y `pti_faults`,
  que alimentan el inspector.
  El inspector es una ventana independiente por proceso (`WindowGroup(for: KBProcessKey.self)`,
  una por PID + start time) con las pestañas **Statistics** —tres grupos visuales (Process, Memory
  y System) con CPU, memoria (Real, Virtual, Private, Shared y Memory Footprint), llamadas
  Mach/Unix, mensajes Mach, cambios de contexto, fallos y page ins—, **Open Files and Ports** y
  **Connections** (historial de flujos del proceso con selección de fila, *Resolve names*
  compartido con Networking y export CSV con `ConnectionHistoryCSV`, siempre de todos los flujos).
  Private/Shared se leen con `kb_task_vm_info_read` (`task_for_pid` + `TASK_VM_INFO`,
  `internal`/`external`): mismo uid desde la app y otros usuarios vía daemon root; los procesos
  protegidos por SIP muestran `—`. `AppModel` fusiona
  `ProcessCollector.metadataSnapshot()`
  cuando el daemon reporta menos procesos que macOS y expone `daemonProcessesIncomplete`; System
  status muestra el aviso y la tabla marca “N restricted”. Para evitar falsos positivos por
  churn normal (la lista del daemon y la metadata local se leen en instantes distintos) exige un
  déficit real (`reported < local`), al menos `max(8, local/20)` PIDs ausentes y 3 snapshots
  consecutivos; el aviso se limpia tras 2 snapshots sin déficit significativo. Con el daemon root actualizado los
  contadores e hilos están completos; sin root quedan restringidos.
- **Kill de procesos.** Las tablas de procesos (CPU, Memory, Energy, Disk I/O y las dos de
  Networking) y el `ProcessInspectorView` comparten `ProcessKillControls`: una entrada destructiva
  «Kill Process…» en el menú contextual y un botón `xmark.octagon` en la cabecera del inspector.
  Ambos abren una confirmación con `Terminate` (SIGTERM) y `Force Kill` (SIGKILL); nunca se envía
  nada sin confirmar. `AppModel.killAvailability(for:)` decide si la acción está activa a partir de
  la identidad conocida, la política (`KBProcessSignalPolicy`) y, para otro uid/root, de
  `usingDaemon && daemonIsRoot && daemonSupportsKill` (`KBCapabilities.kill`). `AppModel.signalProcess`
  enruta: mismo uid (o app root) → `ProcessSignaler.signalLocally`; otro uid/root →
  `ProcessKillClient` pide `system.privilege.admin`, obtiene el external form y llama a
  `DaemonMetricsSource.signalProcess` (`processSignal`). El daemon revalida la identidad con
  `ProcessCollector.identity(pid:)` y `ProcessSignalService` antes y después de la autorización, y
  aplica la misma política con el uid del peer. La disponibilidad exige solo `startTimeUS != 0`;
  para el propio uid los prefijos de sistema no bloquean (Finder, Safari y agentes en
  `/usr/libexec` son matables sin elevar), mientras que otro uid/root conserva el endurecimiento
  completo de rutas y nombres. `signalingKeys` evita peticiones duplicadas
  mientras una señal está en vuelo.
- `MemoryView`: panel dedicado tipo Activity Monitor. En una franja superior fija
  (`KBTheme.cardStripHeight`, 190 pt) van la presión con
  `MemoryPressureChart` y su explicación, la composición App/Wired/Compressed/Cached/Free
  (`SegmentedMeter` + `MeterLegend`) y el detalle Physical Memory / Memory Used / App / Wired /
  Compressed / Cached Files, más una tarjeta de swap con `CapacityBar`. Presión, composición y
  Physical Memory comparten el eje inferior `ChartTimeAxis` (`now` → `-span`). Debajo, el resto del alto,
  `MemoryProcessTable` ordena `CPUProcessRow` por memoria residente con búsqueda, selección e
  inspector. Los valores AM se derivan de `KBMemoryStats` (`appMemoryBytes`,
  `cachedFileBytes`, `activityMonitorUsedBytes`).
- `EnergyView`: panel tipo Activity Monitor. En una franja superior fija
  (`KBTheme.cardStripHeight`, 190 pt) van la batería (`IOPowerSources`:
  carga, tiempo restante, cargando/conector), el consumo total en vatios de los procesos
  visibles y los wake-ups inactivos, cada uno con `Sparkline` de su histórico y un eje inferior
  `ChartTimeAxis` (`now` → `-span`; en Battery `-12h`). La card Battery
  muestra además el gráfico de 12 h de `libsystemstats` (`BatteryChargeChart`: línea cian, bandas
  verdes del periodo en AC y rejilla discontinua) y «Time on AC/Battery» a partir de
  `battery_times`/`battery_states`. Con una sola muestra el gráfico se dibuja como línea plana
  (como Activity Monitor); solo si la API privada no está disponible o el diccionario está
  malformado vuelve a la barra de capacidad. Debajo, el resto
  del alto, `EnergyProcessTable` ordena por `ri_energy_nj`/s con impacto relativo, wake-ups, CPU%,
  PID, USER y `Preventing Sleep` (assertions `PreventUserIdleSystemSleep`/`PreventSystemSleep`
  vía `IOPMCopyAssertionsByProcess`). Energía y wake-ups son acumulativos en `rusage_info_v6` y
  `ProcessCPUTracker` los convierte en tasas por segundo.
- `ApplicationsView`: desinstalador tipo AppCleaner. `AppInventoryCollector` enumera apps en
  `/Applications` y `~/Applications` y widgets/plugins en las carpetas estándar de Library;
  `AppLeftoversCollector` replica sus categorías (Preferencias, ByHost/SyncedPreferences,
  Application Support, Caches, Containers, Application Scripts y Group Containers —con los
  application groups de los entitlements—, Saved State, launch items, Logs, WebKit/HTTPStorages)
  con la coincidencia de AppCleaner (bundle id case-insensitive por `contains`/prefijo,
  nombres sensibles a mayúsculas) y un recorrido profundo de `~/Library` y `/Library`; los bundles
  se clasifican en User/System según las rutas de `BundlePaths.plist` y la tabla filtra por
  origen (**Scope**), búsqueda y **Kind** mediante `Components/CheckboxFilterGroup`, todo en una
  sola línea de cabecera. `kindFilter` puede quedar vacío y oculta todas las filas;
  `scopeFilter` no puede vaciarse. `visibleBundles` aplica Scope, búsqueda y Kind.
  `ApplicationsView` muestra junto a los selectores de sub-pestaña una franja
  `SectionStatsStrip` con cifras grandes: Apps, Widgets y Plugins (`applicationCount`,
  `widgetCount`, `pluginCount`) en el inventario, y Packages, Formulae, Casks y Outdated en
  Homebrew; el contenedor adopta el acento de la sub-pestaña activa. La cabecera de la sección es un
  `SectionHeader` plano: Applications no tiene cards en ninguna sub-pestaña. Los checkboxes, el
  aviso compacto de Full Disk Access, el buscador y **Rescan** comparten esa cabecera.
  `ApplicationsModel` expone `widgetCount`/`pluginCount` (y
  `extensionCount` como suma) y cachea leftovers y
  tamaños; `TrashCoordinator` mueve a la papelera las rutas escribibles del usuario y envía las de
  `/Library` y `/Applications` al daemon root mediante `trashItems`, validado con
  `KBPathPolicy`. Si el borrado deja fallos, `TrashFailureReport` reúne todas las rutas con su
  mensaje y código y `TrashFailureSheet` las muestra en una hoja de 760×580 con texto
  monoespaciado seleccionable, guía de FDA y **Copy Report**; el éxito y el fallo del helper usan
  el alert «Removal finished». La hoja se presenta con `pendingOutcome` una vez cerrada la
  confirmación. Al confirmar se reproduce el crujido de Finder (`finder/move to trash.aif`) con
  `SystemSoundPlayer` (AudioToolbox); como todo UI sound, respeta «Play user interface sound
  effects» y el volumen de efectos, sin preferencia propia.
- `ApplicationsTab`/`HomebrewModel`/`HomebrewRunner`: la sub-pestaña **Homebrew** ejecuta el brew
  detectado en `/opt/homebrew/bin/brew` o `/usr/local/bin/brew` con `info --installed --json=v2`
  —el mismo método que Homebrew.app, cuya cadena aparece en REA en su binario v0.6.0— y decodifica
  `formulae` y `casks`, incluidos `homepage`, `license`, `caveats`, `dependencies`,
  `runtime_dependencies`, `artifacts`, `depends_on` e `installed_time`. La UI no tiene cards: un
  filtro dentro de un contenedor con el material de las tablas reúne el buscador y el checkbox
  **Outdated** (`onlyOutdated`, incluido en `isFiltering` y aplicado en `filtered(_:)`); los
  totales se muestran en la franja de la cabecera. Debajo, dos tablas
  —**Casks** (izquierda) y **Formulae** (derecha)— con split 50/50 arrastrable mediante
  `Components/PanelResizeDivider`
  (compartido con Disk → Volumes); la fracción (ancho de Casks) vive en
  `UIState.homebrew.splitFraction`. Cada tabla
  muestra bajo su título «N installed · N outdated» y, solo al filtrar, «N of M» en la cabecera.
  Dentro de cada cask se distingue Application/CLI.
  `HomebrewRunner` deriva `brewPrefix` del binario y `HomebrewModel` construye
  `installPaths` (kegs, `opt`, Caskroom y targets de artifacts). `HomebrewSizer` estima los tamaños
  con un único `du -sk` sobre esos `sizePaths` (no el disco) y los reparte por paquete.
  `HomebrewModel` refresca bajo demanda en background, conserva los datos si falla un refresco y
  nunca ejecuta `uninstall`: los comandos solo se muestran y se copian al portapapeles, con
  timeout y sin shell (`CommandRunner`).
- `DockIconController`/`DockIconView`: `NSDockTile.contentView` con una vista AppKit que dibuja
  CPU usage/history, red, disco (`IOBlockStorageDriver`), memoria, presión, GPU y energía; el
  controlador vive en `KancerberoApp`, no tiene bucle de polling y se redibuja cuando
  `AppModel.apply` publica una muestra nueva (solo si el snapshot visible cambió) y al cambiar
  `dockIconStyle` por KVO. La preferencia es `@AppStorage("dockIconStyle")` y “Show Application
  Icon” pone el contentView a `nil` para recuperar el icono de la app.
  `AppDelegate.applicationDockMenu` construye el submenú **Dock Icon** del clic derecho en el
  Dock: solo lee y escribe esa misma clave, y el controlador aplica el cambio al instante.
- `StatusBar`: barra inferior contextual; muestra métricas de la sección activa, el estado
  `live`/`paused`/`loading`/`unavailable` (punto + texto) y el estado global
  del daemon/actualización de la fuente correspondiente.
- `SystemStatusView`: ventana “System status” (escena `Window` con id `system-status`, abierta con
  `openWindow(id:)`) desde el indicador Local/Daemon del sidebar, el pill Local/Daemon de la
  barra inferior o el icono de la cabecera del sidebar. Muestra un checklist de aplicación,
  helper embebido,
  colección, privilegios, registro SMAppService, aprobación en Login Items y conexión XPC. `AppModel` expone el estado derivado (`appVersion`, `appBundlePath`,
  `appIsInApplications`, `daemonHelperPresent`, `daemonPlistPresent`, `hasFullDataAccess`,
  `isConnectingToDaemon`) y las acciones
  `retryDaemonConnection`, `repairDaemonService` (unregister + register para re-lanzar la
  aprobación), `revealAppInFinder` y `openApplicationsFolder`. La
  ventana abre Settings/Finder y usa SMAppService; no ejecuta sudo ni scripts. En la parte
  superior del contenido muestra un **Tip** cuando el daemon o la network extension no están
  activos o su versión/build no coincide con la app (salvo en la build App Store): sugiere
  desactivar y volver a activar Kancerbero en Login Items & Extensions (Allow in the Background y
  Network Extensions) y ofrece el botón **Open Login Items**. Las cards muestran en su cabecera la
  **Running version** del componente (o **Not running**), un aviso naranja **Different from
  bundle** con la versión incluida en el tooltip si difiere del bundle, y los botones
  **Disable/Enable** del daemon y del filtro a la derecha. En la build Mac App Store
  (`APP_STORE`) no se reportan componentes ausentes: el banner general, la fila **Bundle
  helper** y la fila **Background service** muestran el aviso genérico de compilación en
  sandbox (`AppStoreLimitations.sandboxedBuildNotice`, con enlace a la ventana **App Store
  version**), la tarjeta Background Services se reduce a esa fila informativa más **Menu bar
  icon** (el login item sí se embebe) y la versión del daemon del rail es **Not included**. En
  App Store **Retry connection** y los avisos de reinstalación del daemon desaparecen, pero se
  mantienen **Setup guide…**, **Open logs folder**, los pasos *To enable background services*
  (menu bar login item y network extension) y **Repair…**: Repair vuelve a registrar el login
  item con `AppModel.repairMenuBarService` y reenvía la activación de la extensión con
  `FilterModel.repairExtension`, sin tocar daemon ni FDA. En la build Developer ID Repair sigue
  desregistrando y registrando el daemon.
- `SetupView`/`SetupModel`/`SetupWindow`: asistente de primer arranque en ambas variantes
  Release. Ventana con rail de 5 pasos y estados en vivo con guías `ActivationGuideView`:
  la build Developer ID muestra Welcome, Background service (daemon), Network extension,
  Optional access (FDA y DNS) y Finish; la build App Store muestra Welcome, Menu bar icon
  (login item), Network extension, Optional access (solo DNS) y Finish. Al auto-presentarse, la
  build normal intenta `registerDaemonService(openApprovalSettings: false)` y
  `filter.enableFilter()`; la de App Store refresca el login item y el filtro, registra el login
  item si está deseado y activa la extensión. Después hace polling cada 2 s con
  `AppModel.refreshDaemonSetupState()`/`refreshMenuBarServiceStatus()` y
  `FilterModel.refreshActivationState(recheckPending:)`. `RootView` lo abre una sola vez
  (`InstallStateStore.shouldAutoPresentOnboarding`, que excluye Debug y lanzamientos de
  diagnóstico; las instalaciones App Store existentes se marcan como migradas), y también desde el
  menú Setup, System status o `--show-setup`. `FilterController.refresh(preservingPendingApproval:)`
  evita que el polling borre el estado de aprobación; `refreshActivationState(recheckPending:)`
  reenvía la activación con throttle al volver de Ajustes.
  `ActivationGuideView` añade la guía del login item de la barra de menús para App Store.
- `KBInstallState`/`InstallStateStore`: registro en
  `~/Library/Application Support/Kancerbero/install-state.json` (directorio `0700`, fichero `0600`,
  escritura atómica). Guarda `firstLaunchAt`, `lastLaunchAt`, `launchCount`, versión/build, macOS,
  ruta, `inApplications`, `onboarding` (`shownAt`/`completedAt`/`skippedAt`) y el snapshot de
  permisos (daemon, XPC, filtro, DNS, FDA). Migra instalaciones existentes mediante claves de
  `UserDefaults` o estado vivo (incluidas las instalaciones App Store anteriores al asistente) y
  conserva el fichero corrupto como `install-state.corrupt-<fecha>.json`.
- `KBLog`/`KBFileLogRotator`/`ApplicationLog`: logs de la app en
  `~/Library/Logs/Kancerbero/kancerbero.log` (rotación ~1 MiB, 3 ficheros, `0600`; directorio
  `0700`), con línea ISO8601 + nivel + categoría y espejo a `os.Logger`. `ApplicationLog` registra
  el arranque, un snapshot cada 15 s (solo cambios) y el cierre; el daemon y la extensión siguen
  usando solo el log unificado. No se registran endpoints, IPs, dominios DNS ni rutas de usuario.
- Persistencia: `@AppStorage("selectedSection")`, `@AppStorage("networkingTab")`,
  `@AppStorage("diskTab")`, `@AppStorage("applicationsTab")`, `@AppStorage("dockIconStyle")` y
  `mainSidebarCollapsed`. El marco de la ventana principal se guarda con el autosave de AppKit
  (`setFrameAutosaveName("KancerberoMainWindow")`) y se restaura al reabrirla; las capturas con
  `--screenshot` no lo sobrescriben. El
  estado de UI de cada sección (filtros, tarjeta activa, selección,
  panel de detalle, tablas expandidas y la fracción del split de Homebrew) vive en `UIState`, un
  `@Observable` inyectado desde
  `KancerberoApp`. Es **solo de sesión**: sobrevive a la destrucción de las vistas al cambiar de
  sección/subpestaña, pero no se guarda en disco. Sí persisten el registro de instalación
  (`install-state.json`) y los logs de la app (`kancerbero.log`). Los overrides `--show-setup`,
  `--setup-step` y `--reset-onboarding` controlan la captura y el reinicio del asistente. Los
  overrides `--networking-focus`,
  `--networking-transport`, `--networking-ip` y `--networking-state` (listas separadas por comas;
  `all` o un valor desconocido no filtran), `--networking-connection-search`,
  `--networking-interface-search`,
  `--networking-process-domain`, `--networking-process-ip` (alias ipv4/ipv6),
  `--networking-process-protocol`, `--networking-process-socket`,
  `--networking-search`, `--networking-resolve-names`, `--networking-dns-search`,
  `--networking-dns-selected`, `--sidebar-collapsed`, `--daemon-*`,
  `--volumes-focus`, `--volumes-maximized`, `--volumes-disk`, `--analyzer-focus`, `--unlock-item`,
  `--disk-io-search`, `--disk-io-selected`, `--disk-io-graph`, `--disk-units`, `--cpu-search`,
  `--cpu-selected`, `--memory-search`, `--memory-selected`, `--energy-search` y
  `--energy-selected` se aplican una sola vez al crear `UIState`. Los overrides
  `--applications-kind` (`none` vacía el filtro) y `--applications-scope` se aplican al crear
  `ApplicationsModel`, y `--applications-homebrew-outdated` al crear `HomebrewModel`; como esos
  modelos viven en `KancerberoApp`, los filtros sobreviven al cambio de sub-pestaña.
  En Networking, `resolveNames` (apagado por defecto) también es de sesión: `AppModel` mantiene
  `hostNames` más una caché negativa y `HostNameResolver` ejecuta `getnameinfo(...,
  NI_NAMEREQD)` en una cola GCD privada con concurrencia limitada, aplicando cada nombre en el
  main actor para que las celdas pasen de IP a hostname de forma incremental.
- Tarjetas colapsables: `UIState.collapsedCardSections` guarda las secciones cuyo dashboard está
  oculto (solo sesión). El botón global del toolbar, delante del selector de intervalo, aplica
  “todo o nada” a todas las secciones y `CollapsibleSectionHeader` añade un control `Hide/Show
  cards` a cada cabecera para cambiar solo esa pestaña; `Cmd+Shift+H` alterna el global. Cada vista
  con cards envuelve su bloque en `if !ui.cardsCollapsed(for:)` con `.transition(.opacity)`; la
  tabla permanece fuera del condicional y absorbe el espacio. Applications no tiene cards: usa
  `SectionHeader` y no muestra el control local, aunque `.applications` siga en el conjunto global
  (el toggle global no produce cambio visible allí). Al colapsar se resetean los filtros que solo
  viven en las tarjetas: `networking.focus`, `disk.volumesFocus` y `disk.analyzerFocus` a
  `.scanned`. Los overrides `--cards-collapsed`, `--cards-expanded` y
  `--cards-collapsed-sections` permiten capturar los estados sin tocar `UserDefaults`.
- Settings: `KancerberoApp` añade una escena nativa `Settings` con `SettingsView`, con tamaño por
  defecto 940×680, mínimo 880×620 y redimensionable. La vista es una ventana propia con barra
  lateral de categorías (`SettingsCategory`: General, Monitoring, Interface, Updates) y panel
  derecho con scroll; las tarjetas (`SettingsCard`) usan el mismo material, radio 16 y borde
  degradado que el resto de la app, y las filas (`SettingsRow`) llevan título, detalle y control a
  la derecha. General agrupa apariencia (`appearanceMode`, aplicada con `KBAppearance.apply`) y
  unidades de disco (`diskByteUnitSystem`); Monitoring, el intervalo de arranque y la ventana de
  conexiones; Interface, las animaciones (con el aviso de Reduce Motion) y el icono del Dock
  (rejilla de `DockIconStyle` y `AppModel.clearHistories()`); Updates, Sparkle y el estado de
  versión, daemon y filtro. El toggle
  “Animate tab changes” persiste en `@AppStorage("tabAnimationsEnabled")` (por defecto `true`) y
  condiciona únicamente las transiciones de cambio de pestaña: `RootView` (secciones),
  `PillTabBar` + `NetworkingView`/`DiskView` (subpestañas) y el resaltado del sidebar. Con
  Reduce Motion activo no se anima aunque el toggle esté encendido.
  El toggle “Animate status bar values” persiste en
  `@AppStorage("statusBarTextAnimationsEnabled")` (por defecto `false`) y controla el
  `numericText` y la animación de las cifras de la barra inferior.
  El selector “Startup interval” persiste en `@AppStorage("startupSamplingInterval")` (por defecto
  `2` s en la edición directa y `5` s en la Mac App Store, que no tiene daemon al que delegar) y
  solo fija el valor inicial de `AppModel.interval`: el selector del toolbar cambia la cadencia de
  la sesión actual sin modificar esa preferencia. Con la ventana oculta o sin ninguna ventana
  visible, y sin un Dock icon activo, el bucle usa `KBPreferences.backgroundInterval` (10 s) para
  no muestrear a plena frecuencia en segundo plano; las notificaciones de ocultar/mostrar y de
  oclusión despiertan el sueño para aplicar el cambio de inmediato.
  El selector “Active window” persiste en
  `@AppStorage("activeConnectionWindowSeconds")` (por defecto `10` s; opciones 5/10/20/30/60/120;
  cualquier otro valor cae al default) y fija la ventana que `AppModel` usa para
  `activeSourceIDs`, el tile Active y su filtro. `AppModel` lee `UserDefaults` en cada tick: subir
  la ventana reincorpora flujos aún presentes en `lastActivityNanoseconds` y bajarla los descarta
  en el siguiente refresco; la caption/hint del tile se actualizan en vivo vía `@AppStorage`.
  Sparklines, hover, paneles de detalle, filtros/foco y LiveDot no se tocan.
- Updates: `UpdaterModel` envuelve `SPUStandardUpdaterController` de **Sparkle 2.10.1** (SPM,
  solo target Kancerbero). `KancerberoApp` lo inyecta en la UI y añade “Check for Updates…” tras
  About; `SettingsView` muestra la sección Updates. `Info.plist` declara `SUFeedURL` (GitHub
  Pages), `SUPublicEDKey`, `SURequireSignedFeed` y `SUVerifyUpdateBeforeExtraction`. En Debug el
  updater no arranca salvo con `KANCERBERO_UPDATE_FEED`; `--screenshot` nunca lo arranca. Tras
  reemplazar el bundle, Sparkle relanza la app: `AppModel` reinicia el daemon si su
  `daemonBuild` no coincide con `KBVersion.daemonBuild` (incluido el fallo de handshake con un
  proceso viejo tras cambiar el build embebido) y `FilterModel` compara el ACK/`FilterStatus`
  con `FilterVersion.expectedBuild`/`expectedMarketing` y el marker
  `filter.lastActivatedExtensionBuild` para lanzar automáticamente la activation request
  `.replace`, con backoff y máximo de intentos; si macOS pide reinicio o aprobación se detiene y
  se muestra el aviso correspondiente. La versión/build de la app se genera en cada compilación (pre-action del scheme) con
  build `YYMMDDHHMM` de 10 dígitos; el ZIP de release es `Kancerbero-<version>.zip`. Las
  identidades de daemon y filtro se anotan en `Config/ComponentVersions.xcconfig` y solo cambian
  cuando cambia su componente. La versión de cada identidad es `<prefijo>.<build>`. En System
  Status, las tarjetas Application, Background Services y Network Filter muestran la versión en
  ejecución como insignia en la banda del título y el panel lateral lista las versiones del
  ejecutable/app bundle (Kancerbero, daemon y filtro). La UI no repite el build. Runbook:
  `docs/updates.md`.
- Disk → Volumes mantiene `expanded`, `volumesFocus`, `volumesDiskID`, `volumeColumnWidths` y
  `volumesSplitFraction` en `UIState`. La pestaña activa se resuelve con `volumesDiskID` y
  `pendingVolumesDiskID` (`--volumes-disk`): la selección de una fila mantiene la pestaña, la
  selección de otra raíz la cambia, y un disco desconectado deja la pestaña de respaldo (raíz de
  `/`, o la primera) sin seleccionar fila. La
  expansión inicial se hace una sola vez (`didExpandVolumesOnce`); los refrescos de inventario solo
  podan ids obsoletos, así que el colapso manual se conserva. Los anchos de columna se comparten
  entre discos y sobreviven a cambiar de pestaña o de sección (solo se conservan en la
  sesión, no en `UserDefaults`). El reparto de los dos paneles (por defecto 0.55) también es de
  sesión.
  Pulsar un rectángulo del treemap limpia el foco, cambia a la pestaña del disco del ítem,
  expande los ancestros y lo selecciona
  (`DiskModel.select`), de modo que el árbol y el detalle siempre apuntan al mismo elemento; el
  árbol no hace scroll-to-selection, así que su posición vertical no cambia.
- Apariencia: el primer botón del toolbar alterna claro/oscuro con un icono `moon`/`sun.max` según
  el modo efectivo. `appearanceMode` persiste en `@AppStorage` (`system` por defecto; valores
  `light`/`dark`); `KBAppearance.apply` asigna `NSApp.appearance`, por lo que el cambio alcanza
  también a las ventanas secundarias y a los menús. El menú contextual del botón ofrece
  “Use System Appearance” para volver a seguir macOS y `KancerberoApp.init` aplica el valor
  guardado antes de crear la primera ventana.
- Captura interna para verificación: `--screenshot`, `--section`, `--tab`, `--disk-tab`,
  `--networking-focus`, `--networking-transport`, `--networking-ip`, `--networking-state`,
  `--networking-connection-search`, `--networking-process-domain`,
  `--networking-process-ip` (alias ipv4/ipv6), `--networking-process-protocol`,
  `--networking-process-socket`, `--networking-search`, `--networking-resolve-names`,
  `--networking-dns-search`, `--networking-dns-selected`,
  `--volumes-focus`, `--volumes-maximized`, `--volumes-disk`, `--analyzer-focus`, `--unlock-item`,
  `--disk-io-search`, `--disk-io-selected`,
  `--disk-io-graph`, `--cpu-search`, `--cpu-selected`, `--memory-search`,
  `--memory-selected`, `--energy-search`, `--energy-selected`, `--screenshot-dock`,
  `--dock-style`, filtros `--daemon-*`, `--sidebar-collapsed` y la clave de `UserDefaults`
  `-appearanceMode light|dark` (ver `docs/verification.md`).

## Flujo de datos

1. **NStat (tráfico y conexiones)**
   - `dlopen` del framework privado y `dlsym` de `NStatManagerCreate`,
     `NStatManagerSetFlags`, `NStatManagerAddAllTCP/UDPWithFilter`,
     `NStatSourceSetDescriptionBlock`, `NStatSourceSetCountsBlock`,
     `NStatSourceQueryDescription`, `NStatSourceQueryCounts`.
   - La identidad (PID, nombre, extremos, estado, interfaz) llega por description y counts.
   - **Los contadores solo son válidos en el diccionario del counts block**; description y
     `NStatSourceCopyProperties` devuelven `rxBytes/txBytes = 0`. Comprobado con tráfico real.
   - Los contadores son acumulados; `CollectionActor` calcula deltas y tasas contra la muestra
     anterior con reloj monótono.

2. **Interfaces**
   - `sysctlnametomib("net.link.generic.system.ifcount")` + `IFMIB_IFDATA/IFDATA_GENERAL`.
   - `struct ifmibdata` con `if_data64`: `ifi_ibytes/obytes` de 64 bits, paquetes, errores,
     drops, MTU, baudrate y `ifmd_flags`.
   - **Importante:** en macOS 27 la ruta `NET_RT_IFLIST2` devuelve los bytes truncados a 32 bits;
     `netstat` usa IFMIB y por eso kancerbero también. Comprobado contra `netstat -ibI`.

3. **Procesos**
   - `proc_listallpids` devuelve **bytes**, no número de PIDs (verificado en macOS 27).
   - `PROC_PIDTASKALLINFO` aporta identidad BSD (pid/ppid/uid/estado/nice/start time) y task info
     (CPU acumulada, RSS/VSZ, hilos, prioridad) en una sola llamada. Si falla, se cae a
     `PROC_PIDTBSDINFO` y se marca `has_task_info = 0`. `proc_pidpath` da la ruta.
   - **Límite real:** sin root, `proc_listallpids` y `proc_pidinfo` solo devuelven procesos del
     uid actual; macOS no expone los demás a un proceso sin el entitlement privado de Apple. El
     daemon root enumera todos. La UI lo indica en la tabla de CPU.

4. **Sockets y ficheros (inspector)**
   - `proc_pidinfo(PROC_PIDLISTFDS)` + `proc_pidfdinfo`.
   - `PROC_PIDFDSOCKETINFO`: `socket_fdinfo.psi.soi_proto.pri_tcp.tcpsi_ini` (puertos, direcciones,
     `tcpsi_state`) o `pri_in` para UDP.
   - `PROC_PIDFDVNODEPATHINFO` para rutas y tamaño de ficheros.
   - `proc_pidfdinfo` exige mismo uid salvo root: el daemon root es necesario para otros usuarios.
   - La pestaña **Open Files and Ports** fusiona por `fd` los descriptores de `PROC_PIDLISTFDS` con
     la información de socket (`protocolLabel`, endpoints y estado). La tabla ordena las columnas
     FD, Type, State y Size con anchos estrechos y máximos acotados, y deja **Name** al final para
     que absorba el ancho restante. `Ports` en Statistics es el
     número de sockets abiertos, el equivalente público más cercano al contador de AM.

## Daemons

- `DaemonsCollector(domain:)` enumera plists de `LaunchDaemons`/`LaunchAgents` y obtiene el
  estado con `LaunchdQuery.jobs()` (`launch_msg("GetJobs")`): el app consulta `gui`/`user` y el
  daemon root consulta `system`. Si `launch_msg` no aplica (p. ej. `system` sin root) se parsea
  `launchctl print <domain>`.
- `launchctl print-disabled <domain>` da el estado disabled; los plists dan programa, argumentos,
  RunAtLoad, KeepAlive, StartInterval, WorkingDirectory y EnvironmentVariables.
- Las acciones usan `LaunchctlRunner` (`/bin/launchctl`, dominio explícito, sin shell):
  `kickstart`, `kill SIGTERM`, `enable`/`disable`, `bootstrap`/`bootout`; restart = stop + start.
- La app enruta `system` al daemon (`daemonServices`/`daemonAction` por XPC) y ejecuta `gui`/`user`
  en local. Sin daemon, `system` es solo lectura.
- La metadata de plists se cachea 30 s; el refresco de la vista es cada 5 s.

## Disk

- **Inventario (`DiskInventoryCollector`)**
  - IOKit: `IOServiceMatching("IOMedia")` y el padre `IOMedia` de cada servicio reconstruyen la
    jerarquía real del IORegistry: disco físico → partición → `AppleAPFSMedia` (contenedor) →
    `AppleAPFSVolume`. Se leen `BSD Name`, `Size`, `Content`, `Whole`, `Leaf`, `UUID` y, en APFS,
    `Role`, `RoleValue`, `VolGroupUUID` y `FullName`.
  - DiskArbitration (`DADiskCreateFromIOMedia` + `DADiskCopyDescription`) aporta nombre de volumen,
    tipo de sistema de ficheros, punto de montaje, UUID de volumen, modelo, protocolo, bus,
    interno/remóvil/expulsable/escribible/cifrado.
  - `getmntinfo` mapea los sistemas montados por `f_mntfromname` (`/dev/diskXsY`). Para cada volumen
    montado, `getattrlist` con `ATTR_VOL_INFO | ATTR_VOL_SIZE | ATTR_VOL_SPACEFREE |
    ATTR_VOL_SPACEAVAIL | ATTR_VOL_SPACEUSED` da el tamaño, libre, disponible y **usado real por
    volumen APFS** (coincide con `CapacityInUse` de `diskutil`).
  - El contenedor APFS hereda el libre de sus volúmenes montados (el espacio es compartido).
  - Las tablas y el detalle usan `KBDiskItem.spaceUsage` (`KBDiskSpaceUsage`): los contenedores
    reportan su usado/libre (desconocido si no hay ningún volumen montado, nunca 0 B), los
    volúmenes solo usado (el libre es compartido del contenedor) y discos/particiones agregan
    unidades contables (contenedores APFS y particiones montadas no-APFS; nunca volúmenes dentro
    de un contenedor ya contado ni la partición que lo contiene), marcando `isPartial` si alguna
    unidad no reporta capacidad. El libre agregado es la suma de libres conocidos (coincide con la
    tarjeta Free), no `capacidad - usado`.
  - El detalle de Volumes es una tarjeta hero (`VolumeHierarchyChart`) con Capacity/Free/Used a la
    izquierda, una barra vertical de volúmenes en medio y un treemap rectangular anidado que sube
    hasta el disco físico para mantener la forma al navegar: filas de particiones,
    columnas de contenedores APFS dentro de cada partición y filas de volúmenes dentro de cada
    contenedor. Si el disco no tiene tabla de particiones, el contenedor APFS es hijo directo del
    disco y se dibuja como primer nivel (imágenes de disco y stores sintetizados, p. ej.
    `disk11 → disk12 → disk12s1`); sus volúmenes siguen apilándose en filas porque el eje se decide
    por rol (partición/contenedor/volumen), no por profundidad. Los dos primeros niveles se
    dimensionan por capacidad (con una porción “Other”
    para el espacio no asignado); el de volúmenes reutiliza `APFSSpaceContext` (volúmenes por
    usado + residual de snapshots/metadatos/volúmenes desmontados + libre). Un contenedor sin
    volumen montado se muestra como desconocido, nunca como 0 B; si la suma de usado excede el
    espacio usable, los segmentos se escalan y se avisa. Cada rectángulo recibe un mínimo visible
    por rol y eje (`minimumExtent`) y el resto se reparte proporcional a la fracción, de modo que
    todas las particiones y volúmenes aparecen aunque las áreas sean aproximadas; los volúmenes
    con fracción 0 (desmontados) reciben un tile compacto (20/22 pt) para que su contenido siga
    visible. Los tiles grandes muestran nombre + usado + porcentaje (o `Not mounted`). Cada
    etiqueta incluye el identificador del dispositivo y el tipo (`disk3s5 · Macintosh HD - Data
    · APFS volume`, `disk0s2 · Container · Partition`) y los padres dejan un inset visible
    (12/9/7 pt normal) alrededor de los hijos para leer la contención. El libre de un contenedor
    con más de un volumen se rotula `Shared free space` (lo comparten sus volúmenes); con un
    único volumen, o en discos/particiones sin APFS, sigue siendo `Free space`. Cada partición
    muestra además su usado y porcentaje alineado a la derecha en la cabecera. Cada partición reserva
    altura suficiente para los volúmenes que contiene (altura recursiva con tope 520/600 pt), de
    modo que las particiones pequeñas muestran su contenido y no hay leyenda debajo del treemap.
    La altura del treemap y de la barra se ajusta al alto disponible de la tarjeta: se mide el
    bloque de cabecera y el gráfico ocupa el resto, dejando 25 pt para el caption de la barra. La
    barra comparte exactamente la altura del treemap (ya no mide 4/5) y ambos terminan a la misma
    línea; con ventanas bajas se mantiene una altura mínima y la tarjeta hace scroll. El cálculo
    adaptativo (420/460…860 pt) queda como fallback cuando no se proporciona `availableHeight`.
    Cuando los volúmenes de un contenedor tienen un reparto de tamaños muy dispar (ratio ≥ 6×), la
    asignación pasa a ser proporcional con un suelo pequeño (10 pt) en vez de repartir mínimos
    iguales: el volumen mayor crece y la proporción se lee de un vistazo; el resto de casos
    conserva el mínimo visible por tile más el reparto proporcional del sobrante. El texto de los
    tiles nunca baja de 11.5 pt (12.5 maximizado) y se trunca antes que reducirse.
    La barra no dibuja líneas de unión con el treemap. Es un
    carril oscuro de esquinas redondeadas que recorre las hojas del disco del alcance: una sección
    por volumen APFS y una por el espacio libre de cada contenedor; las particiones y los
    contenedores no se dibujan. Los volúmenes usan un degradado azul y el espacio libre una trama
    diagonal. Cada sección recibe una altura mínima visible (`VolumeBarLayout.minimumSliceHeight`)
    y el resto se reparte por bytes, así que los bloques mayores crecen cuando hay sitio. La
    selección se resuelve con `selectedSubtreeIDs()`: las secciones del subárbol seleccionado se
    agrupan en runs contiguos, pasan a un degradado cian-azul y se rodean de un contorno luminoso
    (glow + línea) con los extremos redondeados. El resto de la barra queda en azul grisáceo
    oscuro. La barra no lleva tipo ni porcentaje encima; solo la leyenda “of container”/“of
    capacity” debajo. La columna izquierda rotula la capacidad según el alcance (`Disk capacity`,
    `Partition capacity`, `Container capacity`) y bajo el valor muestra con quién se comparte
    (incluido el aviso de uso parcial); Free queda debajo. Used se coloca a la altura de la sección
    seleccionada (calculada con `VolumeBarLayout.selectedCenterY`) y se une a la barra con una
    línea horizontal (`UsedLeaderAnchorKey`), reservando la altura del subtítulo de capacidad para
    no desalinearse. Cuando se selecciona un
    bloque free en el treemap, `selectedFreeContainerID` lo destaca en la barra y en el treemap y
    Used conserva su posición normal. Cada tramo de la barra lleva el `deviceIdentifier` del
    elemento que representa y, al pulsarlo, lo selecciona (`onSelectItem`); los tramos de espacio
    libre mantienen su propio resaltado. Pulsar de nuevo el tramo del elemento ya seleccionado, o
    el elemento en el treemap (`handleBarTap`), quita el resaltado del detalle sin cambiar la
    selección de las tablas; un clic fuera del treemap y de la barra también lo quita. El panel
    sigue mostrando todo el contenido sin ningún tile o tramo resaltado; volver a pulsar restaura
    el resaltado y la x cierra el panel. El treemap y la barra consumen sus propios clics.
    Los gráficos usan `DiskPalette` (paleta hueso para el modo claro: particiones `#e8e2d7`,
    contenedores `#d9d1c3`; los volúmenes usan por defecto la paleta azul grisácea `#c9cbd0`
    `#b9bcc2` `#a9adb4`; free `#f7f3ea`, residual `#d2c9ba`, unallocated `#ddd5c7`, unknown
    `#ede8de`), con tinta cálida oscura para textos y bordes. Los tonos de volumen se asignan por
    tramos de tamaño ocupado (`bytes`, que fija además el área del tile): el mayor usa el tono más
    oscuro y hay como máximo 3 niveles; si solo hay 1 o 2 tamaños distintos se usan 1 o 2 tonos, y
    los volúmenes de igual tamaño comparten tramo. En modo oscuro el treemap resuelve
    una rampa grafito (`DiskTreemapPalette.dark`: papel `#161b22`, partición `#20262f`, contenedor
    `#29313b`, volumen `#333c48`, used `#3a4451`, free `#1a2027`) y tinta clara `#ece7de`, con
    bordes atenuados y la misma rampa de volúmenes invertida para que el mayor siga siendo el más
    oscuro. Con un volumen seleccionado, ese pasa al azul de la
    app (`#4f93cc`) y los demás conservan los grises. El treemap elige los bordes/textos por la
    luminancia relativa del relleno (`contentColor`/`bandColor`): tinta cálida oscura sobre los
    tonos claros. El rectángulo seleccionado usa un trazo de tinta de 2 pt; hover y ancestros
    conservan trazos finos. Las particiones y contenedores reservan una banda superior para su
    etiqueta (`id · nombre · tipo`) y los volúmenes/free/residual se etiquetan dentro si caben.
    El mount point de cada volumen se dibuja en la misma línea que el nombre (izquierda) y el
    tamaño/uso (derecha), comenzando en una columna central común (`layout.bounds.midX`) y alineado
    a la izquierda; las hojas que no cruzan esa columna no lo muestran. No hay pop/tooltip sobre el
    treemap. El detalle termina en el treemap: no hay fila de acciones ni metadata en la tarjeta.
    El menú contextual (cabeceras de disco, filas, tarjeta, tramos de la barra y tiles del treemap)
    ofrece Reveal, Copy ID, Analyze y “Get Info”. Las acciones actúan sobre el elemento pulsado
    (en barra/treemap, el que está bajo el cursor; free/residual → contenedor propietario; el fondo
    usa el seleccionado); Reveal/Analyze se deshabilitan si no está montado y Copy ID siempre está
    activo. “Get Info” abre una ventana por
    `deviceIdentifier` con toda la metadata (Kind, IDs, UUIDs, modelo, etc.); la ventana resuelve
    el elemento desde el inventario vivo y muestra un aviso si ya no existe. Pulsar un rectángulo
    selecciona el ítem; pulsar el
    fondo del treemap selecciona el disco del alcance. En las tablas, la barra de un volumen
    representa su parte del usado del contenedor (el resto usa usado/capacidad). Para contenedores
    y volúmenes APFS se añade una fila “Shared with” con el contenedor y los volúmenes implicados.
    El chrome de la tarjeta conserva sus acentos.
  - El inventario no ejecuta ningún proceso externo. `Encrypted` y `Locked` se leen de las
    propiedades del `IOMedia` (DiskArbitration no siempre las expone en un volumen bloqueado).
    Un volumen APFS cifrado y bloqueado se desbloquea con `diskutil apfs unlockVolume` al pulsar
    Mount: primero en la app, y solo si faltan privilegios en el daemon root.
- **Escaneo (`DiskScanner`)**
  - Una llamada C a `kb_disk_list_directory` por directorio; la capa C usa `open(O_RDONLY |
    O_DIRECTORY)` y `getattrlistbulk` con `ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_ERROR | ATTR_CMN_NAME |
    ATTR_CMN_OBJTYPE | ATTR_CMN_FLAGS`, `ATTR_DIR_MOUNTSTATUS | ATTR_DIR_ALLOCSIZE` y
    `ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE`, con `FSOPT_NOFOLLOW`. `st_flags` se expone para
    detectar `SF_DATALESS`/`SF_FIRMLINK`.
  - DFS iterativo con pila de frames; al cerrar un directorio se construye un `KBDiskNode`
    inmutable. Se retienen los `maxChildrenRetained` hijos mayores y el resto se agrupa en un nodo
    “Other”. `maxDepth` produce hojas truncadas y sus contenidos no se cuentan. Al alcanzar
    `maxNodes` (1 000 000 por defecto), los directorios siguientes se recorren en **modo solo
    conteo**: no se crean nodos, pero sus ficheros, carpetas y bytes se pliegan en el frame
    retenido más cercano, así que los totales y Largest files son completos. El snapshot lleva
    `truncation` (`nodeLimit`/`depthLimit`, `omittedSubtreeCount`, `truncatedNodeCount`) y la UI
    muestra un banner; el árbol visible queda acotado a `maxNodes`.
  - **Cloud y montajes**: `DiskCloudPolicy` reconoce `Library/Mobile Documents` y
    `Library/CloudStorage` (también bajo `/System/Volumes/Data`). Por defecto se adjunta una hoja
    `truncated` y no se desciende; el toggle Cloud los recorre, salta `SF_DATALESS` y aplica un
    timeout por directorio (2 s) y un presupuesto total (10 s) sobre una cola serial con gate
    process-wide. El primer timeout congela la expansión cloud y el escaneo continúa.
    `DiskMountPolicy` clasifica los puntos de montaje con `statfs` (`f_fstypename`, `MNT_LOCAL`,
    `MNT_REMOVABLE`, `/Volumes`): NAS (red) y USB/externo se controlan con toggles independientes;
    los montajes de sistema (`/System/Volumes`, `/dev`, …) se saltan siempre. `KBDiskCloudSummary`
    y `KBDiskMountSummary` viajan en el snapshot y alimentan `truncation`
    (`cloudStorage`/`cloudPlaceholders`/`cloudTimeout`/`networkMounts`/`externalMounts`). Los
    totales excluyen lo omitido; los banners lo explican.
  - Se cuentan hidden y packages, pero no se desciende por symlinks ni por puntos de montaje no
    seleccionados. Los errores `EACCES`/`EPERM` se registran como rutas denegadas.
  - Top-N de mayores archivos por inserción ordenada; progreso cada 100 ms; cancelación cooperativa.
  - Además del Top-N global, se retienen hasta `maxFilesRetainedPerDirectory` (200) ficheros
    directos por directorio para la tabla Contents, con inserción ordenada y un presupuesto global
    `maxRetainedFiles` (100 000) de tipo first-come: cuando se agota, los directorios posteriores
    no retienen ficheros (un directorio ya en su tope aún puede sustituir su entrada menor). Los
    ficheros no entran nunca en `children`; el mapa sigue viendo solo directorios. El total exacto
    de ficheros directos se deriva con `directFileCount` (fileCount menos la suma de los hijos y
    de `truncatedFileCount`, que marca los ficheros contados en modo solo conteo).
  - Snapshots parciales opcionales cada 400 ms (`partial:` en `DiskScanner.scan`): recorren la
    cadena abierta de la pila y reutilizan `closeFrame` para plegar/ordenar, sin mutar la pila
    real. Los frames en `pending` aún no visitados se omiten. Llevan `isPartial: true` y un
    `filesByDirectory` vacío (el panel derecho solo se monta con el snapshot final y así se evita
    una copia CoW del diccionario en cada emisión).
- **Estado y UI (`DiskModel`)**
  - `@MainActor @Observable`, inyectado en `KancerberoApp`. Conserva el inventario, la selección, el
    estado del escaneo, el snapshot final, el `liveSnapshot` parcial, el nodo actual, la selección
    compartida del Analyzer (`selectedNodeID`) y las rutas denegadas. `activeSnapshot` prefiere el
    final y cae al vivo mientras se escanea. `showHidden` arranca en `true`; el mapa y las tablas
    filtran con él y `startScan` lo copia a `options.includeHiddenInLargestFiles`, de modo que los
    ficheros ocultos entran en Largest files solo desde ese escaneo. `selectedNodeID` puede ser la
    ruta de un nodo, de un fichero retenido en Contents (`filesByDirectory`) o de una fila de
    `largestFiles`, y se conserva al cerrar un escaneo si el fichero sigue retenido o en esa lista.
  - `selectNode(_:)` reemplaza la selección normal para rutas de directorio. Para un fichero de
    Contents cuyo padre ya es el foco solo cambia la selección (sin navegar); para un fichero de
    otra carpeta o de `largestFiles`, `nearestNode` resuelve el ancestro que existe en el árbol,
    `focus(on:)` navega y después se restaura la ruta del fichero (la navegación normal sigue
    limpiándola). `file(at:)` resuelve la ruta con un lookup por carpeta padre, sin recorrer el
    árbol. Si el padre real del fichero no es el nodo enfocado (p. ej. quedó plegado en “Other”),
    no se dibuja el sector sintético para no contar sus bytes dos veces.
  - `DiskAnalyzerView` actualiza tarjetas y mapa con `activeSnapshot`; las tablas del panel derecho
    solo se montan con el snapshot final. Mientras tanto se muestra un panel de espera del mismo
    ancho para evitar saltos de layout. `Contents` combina las filas de `node.children` con las de
    `snapshot.files(in: node.path)` convertidas con `KBDiskNode(displayFile:)`; la cabecera
    indica “top N of M files” cuando la retención está truncada. El reparto de altura entre
    Contents y Largest files vive en
    `UIState.DiskUIState.analyzerLargestFilesHeight` (solo sesión) y se acota con
    `DiskAnalyzerSplit`; el divisor horizontal no existe con el foco Folders ni en Denied.
  - `RadialDiskMap` dibuja un sunburst con `Canvas`: anillos = profundidad, ángulo = tamaño
    asignado; hit-test por radio/ángulo. Las etiquetas muestran nombre y tamaño humano en dos
    líneas. El centro muestra el nodo actual y el porcentaje del volumen; un clic selecciona el
    sector y su fila (el mapa resalta el sector exacto y la tabla su ancestro de primer nivel) y el
    fondo/centro/sectores sintéticos limpian la selección, que también se limpia al navegar y al
    iniciar un escaneo; doble clic en un sector baja a ese directorio y doble clic en el centro
    sube un nivel. Un fichero seleccionado en Contents o Largest files se dibuja como sector
    sintético
    (`node.isDirectory == false`) recortado del residual “Other”/“Not scanned”, solo si su padre
    directo es el foco. El sector seleccionado se dibuja el último, por encima de los anillos
    hijos, y crece hacia fuera `min(10, canvasRadius - outerRadius - 3)` pt además del halo; el
    hit-test lo comprueba primero con ese radio expandido. Respeta Reduce Motion.
- **Actividad de E/S (`DiskIOView`)**
  - Host: `kb_disk_io_read` recorre `IOBlockStorageDriver` y suma su `Statistics` (`Bytes
    (Read/Write)`, `Operations (Read/Write)`); `DiskIOReader` y `AppModel` derivan tasas por
    muestra, totales acumulados y los históricos de 120 muestras (bytes y operaciones).
  - Procesos: `rusage_info_v6` (`ri_diskio_bytesread`, `ri_diskio_byteswritten`,
    `ri_logical_writes`), convertidos a tasas por `ProcessCPUTracker`; con daemons antiguos la app
    rellena los procesos del usuario mediante `ProcessIOReader`/`kb_process_io_read`. El gráfico
    (`DiskIOChart`) alterna Data/Operations con el mismo selector glass que Traffic
    (`GraphModeSelector`) y dibuja el mismo ecualizador de barras espejado que
    Traffic —lecturas arriba, escrituras abajo, desde `MirroredBarChart`—; al pasar el ratón,
    una línea vertical y un tooltip muestran la muestra bajo el cursor. La tabla
    (`DiskIOProcessTable`) ordena por actividad con estado, PID y usuario.
- **Límites:** SMART no está expuesto por APIs públicas; los volúmenes desmontados no tienen
  libre/usado; los hard links se cuentan por entrada; clones/snapshots APFS hacen que la suma de
  tamaños no coincida exactamente con el “Used” del contenedor.

## CPU y memoria

- **Fuentes públicas** (`kb_host_stats_read` en `kb_sysctl.c`):
  - `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` → ticks por núcleo
    (`CPU_STATE_USER/SYSTEM/IDLE/NICE`), liberados con `vm_deallocate`.
  - `host_statistics64(HOST_VM_INFO64)` + `host_page_size` → páginas de memoria; `hw.memsize`
    para el total.
  - `sysctlbyname("vm.swapusage")` (`xsw_usage`, ya en bytes) y
    `sysctl({CTL_KERN, KERN_BOOTTIME})`.
  - `getloadavg` para load 1/5/15.
- **CPU por núcleo** (`HostMetricsSampler`): deltas de ticks de 32 bits con resta wrapping
  (`current &- previous`); `used = user + system + nice`, `total = used + idle`; el agregado se
  calcula sumando ticks de todos los núcleos, no promediando porcentajes. La primera muestra no
  tiene baseline y reporta 0.
- **Temperaturas** (`kb_thermal_stats_read` → `ThermalStatsReader`): servicios IOHID de
  temperatura (page `0xff00`, usage `5`) clasificados por `Product` (`eACC`/`pACC`, `PMU tdie<N>`,
  `SOC MTR Temp Sensor`). El paquete usa ACC → tdie → SOC; los sensores por core son los índices
  tdie (o los nombres ACC) y se asignan a cada core lógico con `i × sensores / coreCount`, como
  btop. Apple no publica el mapa real core→sensor, así que el valor es aproximado. `CPUTopology`
  lee `hw.perflevel0/1.logicalcpu` para agrupar Performance/Efficiency. El reader no abre IOHID
  cuando corre como root (el LaunchDaemon de sistema no tiene sesión HID); en modo daemon la app
  rellena la temperatura localmente.
- **Wire (temperaturas):** `KBCoreCPU.temperatureCelsius`, `KBCPUStats.packageTemperatureCelsius`
  y `temperatureSource` son opcionales; un payload sin esas claves decodifica a `nil` y el app
  rellena la temperatura localmente si el daemon es antiguo. No se cambia `KBVersion.schema`.
- **CPU por proceso** (`ProcessCPUTracker`): `PROC_PIDTASKINFO.pti_total_user/system` está en
  unidades mach absolute; se convierte con `mach_timebase_info` cacheado (125/3 en Apple
  silicon, 1/1 en Intel). `cpu% = delta_segundos / elapsed * 100`, primera muestra 0, se recorta
  a `0...100×núcleos`; puede superar 100% en multihilo. Clave `KBProcessKey(pid,startTimeUS)`
  para PID reuse; el diccionario baseline se reemplaza completo en cada tick.
- **Memoria:** `used = active + wired + compressed`; `cached = inactive`;
  `free = total - used - cached` (clamp ≥ 0) para que la barra no supere el total. `top`/Activity
  Monitor usan definiciones distintas de “used”; `free_count` de `vm_statistics64` ya incluye
  speculative y no se suma dos veces.
- **Estado y nice:** en macOS 27 `pbi_status` vale 2 (SRUN) tanto para procesos dormidos como
  activos; se usa `pti_numrunning` (>0 → R, 0 → S) y se conserva el mapeo de `pbi_status` para
  idle/stopped/zombie. `pbi_nice` viene del BSD info. `PRI` es `pti_priority` (escala de task de
  macOS, no paridad con `ps`). Sin task info el estado queda `nil` y la tabla muestra `—`.
- **Wire:** `KBCollectionSnapshot.hostMetrics` es **opcional** (igual que `socketInventory`), así
  que un daemon antiguo decodifica con `nil` y no se sube `KBVersion.schema`. La pestaña muestra
  un aviso si el daemon conectado no reporta estas métricas.
- **Permisos:** CPU global, memoria, swap, load, uptime y procesos propios no requieren root.
  Task info de otros uid y la enumeración de sus PIDs requieren el daemon root; sin él la tabla
  solo lista el uid actual y lo indica. No se usan entitlements privados ni `task_for_pid`.
- **Ventana de tasas:** un delta de contadores solo se convierte en tasa si
  `elapsed >= max(0,2 s, 0,25 × cadencia)` y `elapsed <= max(5 s, 2,5 × cadencia)`
  (`RateTiming`). El mínimo descarta pushes duplicados, cruces local↔daemon y refrescos
  inmediatos; el máximo descarta bases obsoletas (pausa, desconexión, suspensión) sin anular los
  5 s del selector ni los 10 s que acepta el daemon. Se aplica en `AppModel.apply`,
  `CollectionActor.refresh` y `ProcessCPUTracker.annotate`; cuando la cadencia es desconocida
  (petición puntual al daemon, `KancerberoProbe`) el rango es 0,2–30 s.
- **Baselines:** cada snapshot lleva su procedencia (local o daemon); al cambiar de fuente se
  vacían los baselines de red y de proceso. `KBCounters.positiveDelta(from:)` devuelve 0 cuando un
  contador retrocede, nunca el acumulado completo. Así el primer sample de una fuente solo siembra
  baseline y no puede producir el pico de GB/s del arranque. El reloj de las tasas se toma tras leer
  las interfaces; el de CPU de procesos conserva su propio inicio de recolección.

## XPC

- Mach service: `uno.kayros.kancerbero.daemon.service` (label del job y plist: el mismo nombre).
- Protocolo: `handshake`, `subscribe`, `request`, `unsubscribe`; callback `push`.
- `request` transporta un `KBRequestMessage` con `kind`: `trashItems`, `daemonAction`,
  `daemonServices`, `processSignal` y `unlockVolume`. `unlockVolume` es el reintento privilegiado
  del desbloqueo APFS: lleva `deviceIdentifier`, `volumeUUID?` y la contraseña como `Data`, y
  responde in-band con `KBUnlockVolumeResult` (`ok`, `code`, `message`). Es aditivo y no sube
  `schema`; `hello.capabilities.unlock` (opcional, nil en daemons antiguos) anuncia el soporte. `processSignal` lleva `pid`, `startTimeUS`, `expectedUID`,
  `expectedPath` opcional, la señal enumerada y, solo para otro uid/root, el external form de
  Authorization Services; la respuesta es in-band (`KBProcessSignalResult`). La UI deshabilita la
  ruta privilegiada si `hello.capabilities.kill` no está presente (daemon anterior).
- Envelopes `KBWireEnvelope` con `schemaVersion`, `kind`, `sequence` y payload
  `PropertyListEncoder` binario.
- `KBCollectionSnapshot` transporta `socketInventory` y `hostMetrics` como campos opcionales;
  ambos se añadieron sin subir el schema, así que un daemon/app anterior sigue conectando.
- El daemon comparte un único `CollectionActor`; el intervalo efectivo es el de la suscripción
  (0.5–10 s). `KBSubscription` lleva además `needs` (`KBCollectionNeeds`, opcional; ausente en
  apps antiguas y nil = `.all`), de modo que la app pide solo el trabajo extra que la sección
  visible muestra: `.processGPU` (CPU), `.powerAssertions` (Energy) o `.socketInventory`
  (Networking). El daemon antiguo ignora el campo y un daemon nuevo que reciba una suscripción sin
  él lo lee como `.all`. Cambiar el selector de intervalo o la sección reenvía `subscribe` desde
  `DaemonMetricsSource` (`updateSubscription(interval:needs:)`); el daemon cancela la tarea
  anterior y la reemplaza. En modo local, `AppModel` cancela el sueño del bucle de polling para
  aplicar el nuevo intervalo o los nuevos needs de inmediato.
- **Coste del tick (energía).** El colector evita trabajo cuyo resultado no cambia cada 2 s:
  `kb_process_list` cachea nombre (TTL 10 s) y ruta (inmutable por `(pid, start time_us)`) en una
  tabla hash por época que poda los procesos muertos, y sin root se salta `proc_pid_rusage`
  cuando `proc_pidinfo` no pudo leer el task info (el syscall fallaría igual). En
  `CollectionActor`, la lista de GPU por proceso se lee cada 5 s (el tracker conserva el último
  valor y `ProcessGPURate` usa el tiempo real entre lecturas), las power assertions cada 10 s y el
  inventario de sockets cada 30 s y solo con `.socketInventory`; el `socketInventory` cacheado
  solo se adjunta al snapshot cuando ese need está activo, y la térmica IOHID solo se lee con
  `.temperature` (sección CPU visible), fuera del main actor cuando la rellena la app a partir de
  un daemon. `nstat.poll` se mantiene en todos los ticks para no dejar huecos en el tráfico por
  proceso ni en el historial de conexiones; espera 50 ms en vez de 250.
  `AppModel.apply` deriva fuera del main actor las filas (`CPUProcessRow`), el inventario, el
  historial de conexiones y la térmica (`ApplyDerived`), descartando el resultado si llegó un
  snapshot más nuevo mientras se calculaba. Todas las series de historial (procesos, interfaces,
  host/GPU, disco y nstat) se alimentan en cada tick aunque la sección visible no las muestre;
  solo se omiten los extras que no alimentan historiales. En segundo plano sin Dock vivo se
  mantiene el muestreo lento cada 10 s, usando la cadencia efectiva real en `RateTiming` y el
  divisor de tasas; los huecos inválidos (primer tick, wake from sleep, cambio de fuente) no
  añaden ceros a las series de tasa, se reinician los baselines y se salta esa muestra. El
  gráfico de batería solo se lee con la sección Energy visible y cada 5 min.
  `KancerberoProbe bench` mide cada paso.
- **Coste en reposo de la app y componentes siempre activos.** `DockIconController` no tiene
  bucle de polling: se redibuja cuando `AppModel.apply` publica una muestra nueva, solo si el
  snapshot visible cambió, y al cambiar `dockIconStyle` (KVO); con el icono de aplicación no
  hace trabajo. `PulseRing`/`LiveDot` son estáticos (sin `TimelineView` periódico), para que la
  barra de estado y el sidebar no provoquen un `NSHostingView.layout()` continuo de la sección.
  `AppModel.isDashboardVisible` mira la ventana principal (`MainWindowRegistry`), no cualquier
  ventana auxiliar, y el estado del servicio se refresca como mucho cada 30 s en el bucle.
  En la extensión de filtro `FilterCore.flushLocked` solo incluye `status` y `pending` cuando
  cambiaron y usa un temporizador one-shot que solo existe mientras hay trabajo; un filtro o
  DNS en reposo no envía pushes ni despierta a los clientes. `DNSProxyEngine` arma el barrido
  solo mientras hay consultas pendientes. El agente de la barra de menús y `FilterModel`
  reconectan con backoff exponencial (5→60 s) en vez de sondear cada 3 s, y el agente observa un
  `MenuBarBadge` equatable para no redibujar el `NSStatusItem` cuando solo cambian contadores.
- Si no hay daemon, la app usa `CollectionActor` en proceso y vuelve a intentar el daemon al
  arrancar.
- Distribución: el helper y su plist van embebidos en
  `Kancerbero.app/Contents/Library/LaunchDaemons/`; la app los registra con
  `SMAppService.daemon(plistName:)` y el usuario aprueba en Login Items. El cliente usa
  `NSXPCConnection` con `.privileged` para el daemon de sistema. El plist incluye
  `AssociatedBundleIdentifiers`, que asocia el servicio con el icono/nombre de la app. Requiere
  Developer ID + notarización.

## Filtro de red (Network Extension)

- `KancerberoFilter` es una **system extension** (`Contents/Library/SystemExtensions`) con un
  `NEFilterDataProvider` (extension point `com.apple.networkextension.filter-data`). Corre como
  root, en sandbox y en contexto global: no comparte App Group con la app y no tiene UI.
- La app la instala/actualiza con `OSSystemExtensionManager` y configura el filtro con
  `NEFilterManager` (`filterSockets = true`, grade `.firewall`). Requiere aprobar la extensión y
  el aviso de filtrado de contenido; el filtro sigue activo con la app cerrada.
- Canal app↔extensión: la extensión publica **un** endpoint XPC (`NEMachServiceName =
  group.uno.kayros.kancerbero.filter`) y la app conecta con
  `NSXPCConnection(machServiceName:options:.privileged)`. Los protocolos
  `KancerberoFilterXPC`/`KancerberoFilterClientXPC` transportan `FilterEnvelope` con payloads
  `PropertyListEncoder` binario (`FilterWire`). El listener exige un requisito de firma del
  Team ID para aceptar clientes.
- La extensión es la fuente de verdad en ejecución: reglas (`executablePath`) y decisiones
  recordadas se cachean en su propio container para seguir aplicándose tras un reinicio sin la
  app. La app guarda su copia editable en `UserDefaults` y sincroniza al conectar y al cambiar.
- Flujos: `handleNewFlow` resuelve el proceso con `sourceAppAuditToken`/`sourceProcessAuditToken`
  → `audit_token_to_pid` → `proc_pidpath` (en macOS `sourceAppIdentifier` no existe). Un proceso
  vigilado con política `ask` se **pausa**, se envía `FilterRequest` a la app y se reanuda con
  `resumeFlow(_:with:)` al recibir la decisión; TCP puede esperar 60 s, UDP se deniega a los 8 s
  (el sistema descarta UDP a los 10 s). Sin cliente XPC o sin decisión: **deny** (fail-closed).
- Volumen: los veredictos llevan `shouldReport = true` y `statisticsReportFrequency = .medium`;
  `handle(_ report:)` acumula `bytesInboundCount/bytesOutboundCount` por flujo. Son contadores
  agregados del kernel y el tráfico excluido por Apple no se ve.
- La extensión casa reglas por `executablePath`; todas las reglas listadas están activas. La app
  puede crear, borrar y cambiar la política de las reglas, y borrar decisiones recordadas; cada
  mutación persiste su copia y empuja el snapshot completo (`setRules`), que la extensión
  reemplaza y guarda en su `rules.plist`. La ventana de reglas usa
  `setPolicy(_:forRuleID:)` (por `FilterRule.id`) para no depender de `KBProcessInfo`.
- El bloqueo global de conexiones nuevas viaja como `FilterRuleSnapshot.blockAllNewConnections`
  (decodificado con `decodeIfPresent ?? false` para no romper cachés ni payloads antiguos; el
  schema sigue en 1). No es una `FilterRule` y nunca aparece en la lista de reglas. La app lo
  persiste en `UserDefaults` (`filterBlockAll.v1`) y lo reenvía al conectar; la extensión lo
  guarda en su `rules.plist`, así que sigue bloqueando aunque la app esté cerrada. En
  `handleNewFlow` se evalúa antes que reglas y decisiones recordadas: deniega todo con
  `"block all"`, excepto los flujos del propio proceso de la extensión (el reenvío del DNS proxy),
  que quedan siempre permitidos para no romper la resolución. Al activarlo, la extensión resuelve
  y deniega los flujos ya pausados para
  aprobación (con `resolved` para cerrar la hoja) y `applyDecisionLocked` fuerza deny mientras
  siga activo. Los flujos ya establecidos no se tocan.
- La extensión responde a `setRules` con `FilterAck.message = FilterVersion.build` (su propio
  build); la app lo compara con `FilterVersion.expectedBuild`, leído del `Info.plist` del filtro
  embebido, y si no coincide (una extensión anterior responde sin mensaje o con otro build) deja
  de afirmar que bloquea: muestra **Block outdated** y pide reinstalar o reactivar. Los cambios
  del target `KancerberoFilter` (o de `KancerberoFilterContract`/`Resources/Filter`) hacen que
  `prepare-build-version.sh` suba el build en `Config/ComponentVersions.xcconfig`; el
  `CFBundleVersion` de `Resources/Filter/Info.plist` se genera desde ahí y no se edita a mano.
  `scripts/build-release.sh` hace `clean` + `build` y sysextd reemplaza la copia staged que sigue
  corriendo desde `/Library/SystemExtensions`.
- **Historial y resync**: la extensión conserva los flujos cerrados en orden de cierre
  (antiguo→nuevo); la app los invierte a nuevo→antiguo para que `recentBlocks` y el recorte a
  200 sean coherentes tanto en el snapshot como en los pushes. Cada `FilterPush` lleva un
  `sequence` monótono opcional; la app lo rastrea y, si detecta un hueco o un push que no
  decodifica, pide un snapshot completo (`snapshotRequest`) con un solo request en vuelo,
  throttle de 2 s y como máximo dos reintentos. El snapshot incluye su propia `sequence` para
  rechazar una respuesta más antigua que un push ya aplicado. Ambos campos son opcionales y el
  schema sigue en 1.
- UI: pestaña **Filter** (flujos con RX/TX y estado), escudo por fila en **Processes** con el
  badge de la política activa al lado (Ask/Allow/Deny) cuando el proceso está vigilado, hoja de
  aprobación en `RootView` (`FilterApprovalSheet`: icono y nombre grandes, destino a 30 pt,
  anillo de cuenta atrás, selector Remember Once/This app/App + destination y botones
  Allow/Deny; `.interactiveDismissDisabled` y Return/Escape). La decisión es optimista: la hoja se
  cierra al instante y el modelo quita el pending antes de enviar el mensaje XPC; «Disable
  filter» corre en segundo plano sin bloquear el resto. Las operaciones de `NEFilterManager`
  (`loadFromPreferences`/`saveToPreferences`/`removeFromPreferences`) tienen un timeout de 5 s
  con una continuación one-shot, para que un daemon de NetworkExtension que no responde deje el
  estado en `.failed` en vez de colgar la UI. La barra del Filter muestra junto a **Filter flows**
  un resumen de las reglas (total y desglose Allow/Deny/Ask con los colores de `PolicyBadge`) que
  se actualiza con `filter.rules`. Ventana **Filter rules**
  (`FilterRulesView`, abierta con **Filter Rules…** desde el Filter) con estado, reglas y decisiones
  recordadas. La columna **Policy** es un badge pulsable que abre un popover con Ask/Allow/Deny,
  checkmark en la actual y la descripción de cada opción (el `Menu` nativo perdía el color y la
  cápsula del badge dentro de la tabla). Las reglas se pueden eliminar de varias formas:
  seleccionar una fila y usar
  **Delete** en la cabecera de la sección, la papelera de la fila o el menú contextual; todas
  piden confirmación con un `.alert` y borran la regla junto con las decisiones recordadas de esa
  app. Sin selección, el botón de cabecera queda deshabilitado. La pestaña Filter muestra una
  tarjeta siempre visible con el interruptor global: en rojo con pulso y el texto «Blocking new
  connections» cuando está activo, y con un aviso naranja si el filtro está apagado. La barra de
  estado compartida añade un chip rojo **Blocking** (o naranja **Block armed** si la extensión no
  corre, y **Block outdated** si la que corre es una build anterior). Filas de estado en
  **System status**.
- **Panel del login item**: `MenuBarPanelView` muestra el estado real del filtro de red
  (`Network filter` + valor de `FilterHealth`) y los contadores de la sesión `Processed`, `Allowed` y `Denied`
  (`FilterStatus.processedFlows`/`allowedFlows`/`deniedFlows`). `allowedFlows` cuenta todos
  los flujos que pasan, incluidos los que no tienen ninguna regla (estado `.observing`);
  `deniedFlows` cuenta todos los rechazos, por regla o no. **Filter Rules…** abre una
  `Window` propia del login item (`MenuBarRulesView`), no la app: el panel no envía
  `kancerbero://rules`. Esa ventana edita políticas y borra reglas/decisiones en el store
  compartido y empuja el snapshot por `setRules`, igual que `FilterModel`; una vez
  inicializado el store, el agente no adopta reglas de snapshots para no revertir ediciones
  locales.
- Entitlements: en Release, `content-filter-provider-systemextension` en app y extensión,
  `system-extension.install` en la app y `app-sandbox` en la extensión; ambos se firman con
  Developer ID + provisioning profile. En Debug se usan los archivos `-Development.entitlements`
  con el valor sin sufijo (`content-filter-provider`), que es lo que conceden los perfiles Mac
  Team (ver `docs/verification.md`).

## DNS (DNS proxy)

- La **misma system extension** declara un segundo provider con el extension point
  `com.apple.networkextension.dns-proxy` (`KancerberoFilter.DNSProxyProvider`) en
  `Resources/Filter/Info.plist`. Apple ejecuta todos los providers de una sysex en **un único
  proceso** y solo permite **un endpoint XPC con nombre**, así que `FilterDataProvider` y
  `DNSProxyProvider` comparten `FilterCore.shared`, el listener `NEMachServiceName` y el timer de
  flush. `FilterCore` activa el listener al primer provider y lo destruye cuando no queda ninguno.
- El DNS proxy se configura con `NEDNSProxyManager` (independiente de `NEFilterManager`): puede
  capturar con el filtro apagado y viceversa. La app escucha
  `NEDNSProxyConfigurationDidChange` porque solo puede haber un DNS proxy del sistema activo:
  activar el de otra app apaga el nuestro. `DNSProxyController` modela los estados
  unsupported/notInstalled/requiresApproval/activating/disabled/enabled/failed; la activación de
  la sysex se comparte con `FilterController.ensureExtensionInstalled()`.
- `DNSFlowSession` recibe los flujos UDP y TCP del puerto 53, los abre y los **reenvía al resolver
  original** con `NWConnection` (`setMetadata(on:)` propaga la identidad). El reenvío ocurre antes
  de parsear: un paquete malformado o un fallo del parser nunca rompe la resolución. Sin resolver
  numérico el flujo se cierra con error, nunca se bloquea el DNS en silencio.
- UDP usa `readDatagrams`/`writeDatagrams` con el endpoint de cada datagrama; TCP usa `readData`,
  `write` y `DNSTCPFramer` (prefijo de longitud de 2 bytes, reensamblado acotado a 128 KiB). La
  consulta crea un `DNSQueryRecord`; la respuesta actualiza el mismo UUID con `rcode`, respuestas
  (A/AAAA/CNAME/PTR/NS/SRV/TXT, máximo 8) y latencia. El timeout de 5 s marca `unanswered`.
- Atribución: `NEFlowMetaData.sourceAppAuditToken` permite resolver PID y ruta reales. Las
  consultas que hace el resolvedor del sistema aparecen como `mDNSResponder`; las que abre la app
  directamente, como la app. DoH/DoT no son visibles y mDNS (5353) no pasa por este proxy.
- `DNSMessage.swift` es un parser puro (Foundation + Darwin, sin `libresolv`) con límites de
  tamaño, labels, punteros de compresión (detección de bucles) y `rdlength`; se prueba standalone
  con `Tests/KancerberoTests/DNSMessageTests.swift`.
- Estado y transporte: la extensión guarda hasta 500 registros en memoria (sin disco) y los
  empuja en `FilterPush.dns` (máximo 64 por flush) con `removedDNS`; el snapshot inicial incluye
  `dnsQueries`. Al llegar al tope, `pruneLocked` expulsa el registro con `startedAt` más antiguo
  y lo añade a `removedDNS`, así que la tabla sigue aceptando consultas nuevas. `FilterStatus`
  añade `dnsProxyRunning` y `dnsLastError`. Los campos son opcionales y no se sube el schema, así
  que app y extensión de versiones distintas siguen conectando.
- UI: sub-pestaña **DNS** (`NetworkingTab.dns`) con tabla Time/Process/Domain/Type/Answer/
  Latency/RCode/Resolver, búsqueda, selección y orden, estados de captura y aviso de build
  antiguo; en la barra de búsqueda, junto al filtro, el estado y los cuatro contadores
  (consultas, q/min, dominios y fallos), y el aviso **DoH/DoT not captured** con un popover que
  aparece tras 400 ms de hover y se mantiene mientras el ratón siga encima. La pestaña
  muestra la última captura aunque el proxy esté apagado.
- Entitlements: `dns-proxy-systemextension` (Release) o `dns-proxy` (Debug/App Store) en app y
  extensión, más `com.apple.security.network.client` en la extensión para el reenvío. Los perfiles
  Developer ID deben habilitar **DNS Proxy** en ambos App IDs.

## Variante Mac App Store

- El target `KancerberoAppStore` (mismo bundle ID `uno.kayros.kancerbero`) comparte
  `Sources/Kancerbero` con la app Developer ID y compila con `APP_STORE` (Swift) y `APP_STORE=1`
  (C) en todas sus configuraciones; la scheme `Kancerbero-AppStore` lo archiva con la
  configuración `AppStore`. No enlaza Sparkle, no embebe el daemon y sí la system extension actual.
- Con `APP_STORE`: `UpdaterModel` es un stub (actualizaciones por la App Store), el menú Daemon
  desaparece, `AppModel` arranca solo el bucle local, el registro/auto-registro/conexión del daemon
  y las acciones privilegiadas quedan desactivadas, y las APIs privadas se mantienen compiladas
  (máxima funcionalidad) con sus fallbacks actuales. El menú **Setup**, el asistente de primer
  arranque y **Repair** sí existen, adaptados al login item de la barra de menús y a la network
  extension (sin daemon ni FDA).
- Sandbox del analyzer: `ScanRoot` envuelve una URL con security scope en el build App Store y una
  ruta normal en Developer ID; el bookmark se guarda en `UserDefaults` y se resuelve al relanzar.
  La UI usa “Choose Folder…”, oculta la ruta editable y muestra los toggles Cloud/NAS/USB, y
  explica las rutas denegadas por el sandbox. `--disk-path` se ignora y `--disk-scan` solo repite
  un bookmark.
- La ventana **App Store version** (`AppStoreLimitationsView`) explica las limitaciones y enlaza a
  `https://kayros.uno`; los avisos `AppStoreLimitationNotice` aparecen en Settings, Daemons,
  Applications, System status y el aviso del analyzer.
- Entitlements: `app-sandbox`, `files.user-selected.read-only`, `files.bookmarks.app-scope`,
  `network.client`, Network Extension, system-extension y app group. Firma automática con Apple
  Distribution/Mac Team Store al exportar; Developer ID (Release, Sparkle, daemon, perfiles) no
  cambia.

## Modos

| Modo | Significado |
|---|---|
| `localFullNStat` | NetworkStatistics disponible en proceso |
| `localDegraded` | NetworkStatistics no disponible; solo libproc/sysctl |
| `daemonFull` | Daemon root: todos los usuarios |
| `daemonRestricted` | Daemon sin root: mismo uid |
| `interfacesOnly` | Sin procesos ni conexiones |
