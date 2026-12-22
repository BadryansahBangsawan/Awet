import Foundation

extension Process {
    /// Waits for a process that may have been started on another thread. `waitUntilExit` only hears of the end on the
    /// thread that called `run()`; anywhere else it can wait for good although the process is gone.
    public func waitForEnd() async {
        while isRunning {
            // Not `Task.sleep`: in a cancelled task that returns at once and this would spin.
            await withCheckedContinuation { done in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { done.resume() }
            }
        }
    }
}
