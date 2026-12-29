import TestContent

/// Keeps `TestContent` in the test bundle: the linker drops a static
/// library nothing refers to, and its constructor with it.
let testContent: @convention(c) () -> Void = workout_use_test_content
