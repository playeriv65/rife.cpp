// Not with setTimeout or setInterval in the page of others: a page can end all timers of its window, and those of an extension or an app in it have numbers of the same row. Safari has nothing else
interface Scheduler {
  postTask(work: () => void, options: { delay: number }): Promise<void>;
}

export const wait = (ms: number): Promise<void> => {
  const { scheduler } = globalThis as { scheduler?: Scheduler };
  return scheduler ? scheduler.postTask(() => {}, { delay: ms }) : new Promise((done) => setTimeout(done, ms));
};
