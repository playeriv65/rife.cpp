package com.playeriv65.rife

import java.util.concurrent.ExecutionException
import java.util.concurrent.FutureTask

/** An engine for one kind of [video]. It opens on a thread of its own, so that whoever waits for it can be interrupted. */
internal class Engine(private val library: Library, val video: Video, model: String, cache: String, level: String) {
    private var handle = 0L
    private var closed = false
    private val opening = FutureTask {
        val opened = library.open(model, cache, level, video)
        synchronized(this) { if (closed) library.close(opened) else handle = opened }
    }.also { Thread(it, "rife").start() }

    /** Returns when the driver has compiled what a new frame needs. */
    fun await() {
        try {
            opening.get()
        } catch (error: ExecutionException) {
            throw error.cause ?: error
        }
        while (!use(library::ready)) Thread.sleep(5)
    }

    /** Never beside [close] or another call. */
    fun <T> use(work: (Long) -> T): T = synchronized(this) {
        check(!closed) { "it is closed" }
        work(handle)
    }

    fun close() = synchronized(this) {
        if (!closed && handle != 0L) library.close(handle)
        closed = true
    }
}
