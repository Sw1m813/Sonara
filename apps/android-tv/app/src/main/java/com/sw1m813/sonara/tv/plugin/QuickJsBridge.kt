// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.plugin

interface JsRuntime {
    fun run(prelude: ByteArray, input: ByteArray, callback: QuickJsBridge.HostCallback, timeoutMs: Int): ByteArray?
}

object QuickJsBridge : JsRuntime {
    init {
        System.loadLibrary("sonara_tv_qjs")
    }

    interface HostCallback {
        /**
         * Handles a synchronous host call from QuickJS.
         * Returns UTF-8 JSON bytes on success, or sets `errOut[0] = 1` and returns UTF-8 error message bytes.
         */
        fun onHostCall(op: String, json: ByteArray, errOut: IntArray): ByteArray?
    }

    override fun run(
        prelude: ByteArray,
        input: ByteArray,
        callback: HostCallback,
        timeoutMs: Int,
    ): ByteArray? = nativeRun(prelude, input, callback, timeoutMs)

    @JvmStatic
    private external fun nativeRun(
        prelude: ByteArray,
        input: ByteArray,
        callback: HostCallback,
        timeoutMs: Int,
    ): ByteArray?
}
