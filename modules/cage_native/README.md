# CAGE Native / нативные компоненты

[English](#english) · [Русский](#русский)

## English

**Add a behaviour to a scene node.** Select a Node, Node2D, Control or Node3D in the Scene tree, click **Attach Script**, choose **Rust (.rs)** or **C++ (.cpp)**, pick an existing project directory, and create the file. Typing a native extension into the usual path box selects its language. C++ can also create a sibling **.hpp** or **.h**; an existing header is never overwritten. The editor opens the chosen source file, not its generated binding. An existing CAGE behaviour can be attached again to a different node without overwriting its source.

**Expose only what should be editable.** The following lines in an ordinary Rust or C++ file declare typed properties of the attached behaviour. A generated GDScript adapter uses real `@export` metadata; the standard Inspector, undo/redo and scene serialization handle those properties. Locals in the native function are not exported. The default templates show their fields immediately. Groups are available if explicitly desired.

~~~cpp
// @export_category Motion
// @export speed: float = 2.0 | range(-20, 20, 0.1)
// @export moving: bool = true
// @export caption: String = "Cargo lift"
// @export target: NodePath = ""
// @export offset: Vector3 = [0, 1, 0]
~~~

Supported declaration types: `bool`, `int`, `float`, `String`, `NodePath`, `Vector2`, `Vector3`, `Color` (4 numbers). Use ordinary JSON literals for defaults; a numeric range accepts min, max and optional positive step. `// @export_group Movement` creates a foldable group. After changing declarations or native code, **Build Rust / C++ → Run selected action → confirm build**, then **reopen the project**. Old saved instance values with the same names/types are retained. Rename/removal of a serialized property is a schema change; migrate old scenes explicitly.

**What actually executes.** The authored `cage_node_tick` is compiled by `rustc` or a C++17 compiler and registered as a real GDExtension method; the compiler is not run on attach, project open, or game startup. The generated non-tool node binding in `res://native/bindings` forwards scene-ready, process, fixed-physics and tree-exit callbacks to the binary. The borrowed `CageNode` is valid only for the callback, not for retaining or transferring to worker threads. It can read/write the node's numeric, boolean and string properties, move a spatial/2D node, and call zero-argument methods. For custom binding/engine API work the editable bridge and the complete upstream `gdextension_interface.h` are included with each module. This is native component authoring, **not** GDScript interpreted as Rust, a general Rust/C++ language server, or a full native debugger.

**Reading source.** The Script workspace picks Rust or C/C++ syntax colours from the file extension. Rust, C++ and C have distinct vector badges in the left script list, the FileSystem dock and (where applicable) the language chooser. Highlighting covers keywords, strings, types, numerics, comments and common native constructs such as Rust lifetimes/raw strings and C/C++ directives. It is lexical highlighting, not semantic analysis. Files opened as generic text in an older editor get the language default on upgrade. You can still select Plain Text or a different highlighter afterwards.

**Toolchain & export.** Source creation uses Python 3. Builds require a C++17 compiler/linker for both languages and target `rustc` plus standard library for Rust (template uses Rust 1.77+). **CAGE Studio → Native Sources → Check toolchain** shows actual resolved tools. Running a native module is equivalent to executing trusted local code. A failed compile does not replace the previous registered library or its property binding. Build once per target and use the Linux export preset or your normal export preset; the exported player loads native binaries without the source/compiler. Cross-target build requires the target SDK and linker; editor UI is not a substitute for them. The verified platform here is Linux x86_64.

## Русский

1. Выберите узел сцены и нажмите **«Присоединить скрипт»**. В списке языков появились **Rust (.rs)** и **C++ (.cpp)**. Можно сразу ввести `res://scripts/test.rs` (папка должна существовать). Для C++ можно создать только `.cpp` или пару с `.hpp` / `.h`. Чужие файлы не перезаписываются.
2. Откроется **ваш исходник**. Строки `// @export` из примера выше задают свойства обычного Инспектора: диапазоны, числа, флажки, строки, пути и векторы. Локальные переменные не становятся публичными. Значения можно переопределять отдельно для каждого узла и сохранять в сцену. В стартовом шаблоне свойства сразу видны, без раскрытия группы.
3. Нажмите **«Собрать Rust / C++»** в рабочем пространстве скриптов, затем **«Выполнить»** и подтвердите сборку только доверенного кода. Теперь **переоткройте проект**: зарегистрированные библиотеки не перегружаются на ходу. Если добавили новый `@export`, он появится в Инспекторе. При ошибке компиляции старая регистрация и привязка не заменяются.
4. Для двух языков нужны Python 3 и компилятор C++; для Rust дополнительно `rustc` и библиотека нужной целевой платформы. Проверка инструментов находится в панели нативных исходников CAGE Studio. При создании файлов, открытии проекта или запуске игры компиляции нет. На другой платформе нужна сборка для этой платформы; в экспортированный Linux-плеер компиляторы не нужны.

`native/bindings/` содержит служебный скрипт, который вызывает скомпилированный код на этом же узле. Свойства отражаются штатными метаданными движка; это не отдельный инспектор и не ручное программирование промежуточного GDScript. Не меняйте служебный скрипт вручную. Полноценный отладчик Rust/C++, Cargo-workspace и произвольная горячая перезагрузка этой поставкой не заявлены.

После обновления, в том числе для уже открывавшихся файлов, подсветка синтаксиса определяется по расширению. Значки языков видны в левом списке скриптов и в файловой системе, для Rust и C++ также в выборе языка. Rust распознаёт, например, времена жизни и сырые строки; C/C++ распознаёт директивы препроцессора. Это лексическая подсветка, а не семантическая проверка кода. Позже можно самостоятельно вернуть Plain Text или выбрать другую подсветку.
