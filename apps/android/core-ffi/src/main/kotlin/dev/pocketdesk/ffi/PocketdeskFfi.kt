@file:OptIn(kotlin.ExperimentalUnsignedTypes::class)

package dev.pocketdesk.ffi

import kotlinx.coroutines.launch

private object Utf8Codec {
    fun maxBytes(value: String): Int = value.length * 3
}

private val <First, Second> Pair<First, Second>.field0: First get() = first
private val <First, Second> Pair<First, Second>.field1: Second get() = second
private val <First, Second, Third> Triple<First, Second, Third>.field0: First get() = first
private val <First, Second, Third> Triple<First, Second, Third>.field1: Second get() = second
private val <First, Second, Third> Triple<First, Second, Third>.field2: Third get() = third

class FfiException(message: String) : RuntimeException(message)

internal class BoltFfiErrorBufferException(val bytes: ByteArray) : RuntimeException("BoltFFI call failed")

private object DirectVectorCodec {
    fun readBooleanArray(bytes: ByteArray): BooleanArray =
        BooleanArray(bytes.size) { index -> bytes[index] != 0.toByte() }

    fun readByteArray(bytes: ByteArray): ByteArray = bytes

    fun writeBooleanArray(values: BooleanArray): ByteArray =
        ByteArray(values.size) { index -> if (values[index]) 1.toByte() else 0.toByte() }

    fun writeByteArray(values: ByteArray): ByteArray = values

    fun readShortArray(bytes: ByteArray): ShortArray {
        val values = ShortArray(elementCount(bytes, 2))
        nativeBuffer(bytes).asShortBuffer().get(values)
        return values
    }

    fun readUShortArray(bytes: ByteArray): UShortArray =
        readShortArray(bytes).toUShortArray()

    fun writeShortArray(values: ShortArray): ByteArray {
        val bytes = ByteArray(values.size * 2)
        nativeBuffer(bytes).asShortBuffer().put(values)
        return bytes
    }

    fun writeUShortArray(values: UShortArray): ByteArray =
        writeShortArray(values.asShortArray())

    fun readIntArray(bytes: ByteArray): IntArray {
        val values = IntArray(elementCount(bytes, 4))
        nativeBuffer(bytes).asIntBuffer().get(values)
        return values
    }

    fun readUIntArray(bytes: ByteArray): UIntArray =
        readIntArray(bytes).toUIntArray()

    fun writeIntArray(values: IntArray): ByteArray {
        val bytes = ByteArray(values.size * 4)
        nativeBuffer(bytes).asIntBuffer().put(values)
        return bytes
    }

    fun writeUIntArray(values: UIntArray): ByteArray =
        writeIntArray(values.asIntArray())

    fun readLongArray(bytes: ByteArray): LongArray {
        val values = LongArray(elementCount(bytes, 8))
        nativeBuffer(bytes).asLongBuffer().get(values)
        return values
    }

    fun readULongArray(bytes: ByteArray): ULongArray =
        readLongArray(bytes).toULongArray()

    fun writeLongArray(values: LongArray): ByteArray {
        val bytes = ByteArray(values.size * 8)
        nativeBuffer(bytes).asLongBuffer().put(values)
        return bytes
    }

    fun writeULongArray(values: ULongArray): ByteArray =
        writeLongArray(values.asLongArray())

    fun readFloatArray(bytes: ByteArray): FloatArray {
        val values = FloatArray(elementCount(bytes, 4))
        nativeBuffer(bytes).asFloatBuffer().get(values)
        return values
    }

    fun writeFloatArray(values: FloatArray): ByteArray {
        val bytes = ByteArray(values.size * 4)
        nativeBuffer(bytes).asFloatBuffer().put(values)
        return bytes
    }

    fun readDoubleArray(bytes: ByteArray): DoubleArray {
        val values = DoubleArray(elementCount(bytes, 8))
        nativeBuffer(bytes).asDoubleBuffer().get(values)
        return values
    }

    fun writeDoubleArray(values: DoubleArray): ByteArray {
        val bytes = ByteArray(values.size * 8)
        nativeBuffer(bytes).asDoubleBuffer().put(values)
        return bytes
    }

    private fun nativeBuffer(bytes: ByteArray): java.nio.ByteBuffer =
        java.nio.ByteBuffer
            .wrap(bytes)
            .order(java.nio.ByteOrder.nativeOrder())

    private fun elementCount(bytes: ByteArray, width: Int): Int {
        require(bytes.size % width == 0)
        return bytes.size / width
    }
}

internal class WireReader(private val bytes: ByteArray) {
    private var position = 0

    fun skip(count: Int): WireReader {
        if (count > bytes.size - position) {
            throw IndexOutOfBoundsException("Wire read past the end of the payload")
        }
        position += count
        return this
    }

    fun readBool(): Boolean = readI8() != 0.toByte()

    fun readI8(): Byte {
        val value = bytes[position]
        position += 1
        return value
    }

    fun readU8(): UByte = readI8().toUByte()

    fun readI16(): Short {
        val value =
            (bytes[position].toInt() and 0xff) or
                ((bytes[position + 1].toInt() and 0xff) shl 8)
        position += 2
        return value.toShort()
    }

    fun readU16(): UShort = readI16().toUShort()

    fun readI32(): Int {
        val value =
            (bytes[position].toInt() and 0xff) or
                ((bytes[position + 1].toInt() and 0xff) shl 8) or
                ((bytes[position + 2].toInt() and 0xff) shl 16) or
                ((bytes[position + 3].toInt() and 0xff) shl 24)
        position += 4
        return value
    }

    fun readU32(): UInt = readI32().toUInt()

    fun readI64(): Long {
        val low = readI32().toLong() and 0xffffffffL
        val high = readI32().toLong() and 0xffffffffL
        return low or (high shl 32)
    }

    fun readU64(): ULong = readI64().toULong()

    fun readF32(): Float = java.lang.Float.intBitsToFloat(readI32())

    fun readF64(): Double = java.lang.Double.longBitsToDouble(readI64())

    fun readOptionalBool(): Boolean? = readOptional { it.readBool() }

    fun readOptionalI8(): Byte? = readOptional { it.readI8() }

    fun readOptionalU8(): UByte? = readOptional { it.readU8() }

    fun readOptionalI16(): Short? = readOptional { it.readI16() }

    fun readOptionalU16(): UShort? = readOptional { it.readU16() }

    fun readOptionalI32(): Int? = readOptional { it.readI32() }

    fun readOptionalU32(): UInt? = readOptional { it.readU32() }

    fun readOptionalI64(): Long? = readOptional { it.readI64() }

    fun readOptionalU64(): ULong? = readOptional { it.readU64() }

    fun readOptionalF32(): Float? = readOptional { it.readF32() }

    fun readOptionalF64(): Double? = readOptional { it.readF64() }

    fun readString(): String {
        val length = readU32().toInt()
        val value = String(bytes, position, length, Charsets.UTF_8)
        position += length
        return value
    }

    fun readBytes(): ByteArray {
        val length = readU32().toInt()
        val value = bytes.copyOfRange(position, position + length)
        position += length
        return value
    }

    fun readBooleanArray(): BooleanArray {
        val length = readU32().toInt()
        return BooleanArray(length) { readBool() }
    }

    fun readByteArray(): ByteArray = readBytes()

    fun readShortArray(): ShortArray {
        val length = readU32().toInt()
        val byteCount = length * 2
        val values = ShortArray(length)
        java.nio.ByteBuffer
            .wrap(bytes, position, byteCount)
            .order(java.nio.ByteOrder.LITTLE_ENDIAN)
            .asShortBuffer()
            .get(values)
        position += byteCount
        return values
    }

    fun readUShortArray(): UShortArray =
        readShortArray().toUShortArray()

    fun readIntArray(): IntArray {
        val length = readU32().toInt()
        val byteCount = length * 4
        val values = IntArray(length)
        java.nio.ByteBuffer
            .wrap(bytes, position, byteCount)
            .order(java.nio.ByteOrder.LITTLE_ENDIAN)
            .asIntBuffer()
            .get(values)
        position += byteCount
        return values
    }

    fun readUIntArray(): UIntArray =
        readIntArray().toUIntArray()

    fun readLongArray(): LongArray {
        val length = readU32().toInt()
        val byteCount = length * 8
        val values = LongArray(length)
        java.nio.ByteBuffer
            .wrap(bytes, position, byteCount)
            .order(java.nio.ByteOrder.LITTLE_ENDIAN)
            .asLongBuffer()
            .get(values)
        position += byteCount
        return values
    }

    fun readULongArray(): ULongArray =
        readLongArray().toULongArray()

    fun readFloatArray(): FloatArray {
        val length = readU32().toInt()
        val byteCount = length * 4
        val values = FloatArray(length)
        java.nio.ByteBuffer
            .wrap(bytes, position, byteCount)
            .order(java.nio.ByteOrder.LITTLE_ENDIAN)
            .asFloatBuffer()
            .get(values)
        position += byteCount
        return values
    }

    fun readDoubleArray(): DoubleArray {
        val length = readU32().toInt()
        val byteCount = length * 8
        val values = DoubleArray(length)
        java.nio.ByteBuffer
            .wrap(bytes, position, byteCount)
            .order(java.nio.ByteOrder.LITTLE_ENDIAN)
            .asDoubleBuffer()
            .get(values)
        position += byteCount
        return values
    }

    fun <T> readOptionalValue(read: (WireReader) -> T): T? = readOptional(read)

    fun <T> readSequence(read: (WireReader) -> T): List<T> {
        val length = readU32().toInt()
        return List(length) { read(this) }
    }

    fun <K, V> readMap(readKey: (WireReader) -> K, readValue: (WireReader) -> V): kotlin.collections.Map<K, V> {
        val length = readU32().toInt()
        val values = LinkedHashMap<K, V>(length)
        repeat(length) {
            val key = readKey(this)
            if (values.containsKey(key)) {
                throw IllegalArgumentException("duplicate map key")
            }
            values[key] = readValue(this)
        }
        return values
    }

    private inline fun <T> readOptional(read: (WireReader) -> T): T? {
        return when (readU8().toInt()) {
            0 -> null
            1 -> read(this)
            else -> throw IllegalArgumentException("invalid optional wire tag")
        }
    }
}

internal class WireWriter(initialCapacity: Int) {
    private var buffer = java.nio.ByteBuffer
        .allocateDirect(initialCapacity)
        .order(java.nio.ByteOrder.LITTLE_ENDIAN)
    private var position = 0

    fun reset(requiredCapacity: Int) {
        if (buffer.capacity() < requiredCapacity) {
            buffer = java.nio.ByteBuffer
                .allocateDirect(requiredCapacity)
                .order(java.nio.ByteOrder.LITTLE_ENDIAN)
        }
        position = 0
    }

    fun toByteArray(): ByteArray {
        val bytes = ByteArray(position)
        val view = buffer.duplicate()
        view.position(0)
        view.get(bytes, 0, position)
        return bytes
    }

    fun directBuffer(): java.nio.ByteBuffer = buffer

    fun size(): Int = position

    fun writeBool(value: Boolean) {
        ensureCapacity(1)
        buffer.put(position, if (value) 1.toByte() else 0.toByte())
        position += 1
    }

    fun writeI8(value: Byte) {
        ensureCapacity(1)
        buffer.put(position, value)
        position += 1
    }

    fun writeU8(value: UByte) {
        writeI8(value.toByte())
    }

    fun writeI16(value: Short) {
        ensureCapacity(2)
        buffer.putShort(position, value)
        position += 2
    }

    fun writeU16(value: UShort) {
        writeI16(value.toShort())
    }

    fun writeI32(value: Int) {
        ensureCapacity(4)
        buffer.putInt(position, value)
        position += 4
    }

    fun writeU32(value: UInt) {
        writeI32(value.toInt())
    }

    fun writeI64(value: Long) {
        ensureCapacity(8)
        buffer.putLong(position, value)
        position += 8
    }

    fun writeU64(value: ULong) {
        writeI64(value.toLong())
    }

    fun writeF32(value: Float) {
        writeI32(java.lang.Float.floatToRawIntBits(value))
    }

    fun writeF64(value: Double) {
        writeI64(java.lang.Double.doubleToRawLongBits(value))
    }

    fun writeOptionalBool(value: Boolean?) = writeOptional(value) { writer, present ->
        writer.writeBool(present)
    }

    fun writeOptionalI8(value: Byte?) = writeOptional(value) { writer, present ->
        writer.writeI8(present)
    }

    fun writeOptionalU8(value: UByte?) = writeOptional(value) { writer, present ->
        writer.writeU8(present)
    }

    fun writeOptionalI16(value: Short?) = writeOptional(value) { writer, present ->
        writer.writeI16(present)
    }

    fun writeOptionalU16(value: UShort?) = writeOptional(value) { writer, present ->
        writer.writeU16(present)
    }

    fun writeOptionalI32(value: Int?) = writeOptional(value) { writer, present ->
        writer.writeI32(present)
    }

    fun writeOptionalU32(value: UInt?) = writeOptional(value) { writer, present ->
        writer.writeU32(present)
    }

    fun writeOptionalI64(value: Long?) = writeOptional(value) { writer, present ->
        writer.writeI64(present)
    }

    fun writeOptionalU64(value: ULong?) = writeOptional(value) { writer, present ->
        writer.writeU64(present)
    }

    fun writeOptionalF32(value: Float?) = writeOptional(value) { writer, present ->
        writer.writeF32(present)
    }

    fun writeOptionalF64(value: Double?) = writeOptional(value) { writer, present ->
        writer.writeF64(present)
    }

    fun writeString(value: String) {
        val bytes = value.toByteArray(Charsets.UTF_8)
        writeU32(bytes.size.toUInt())
        writeBytesRaw(bytes)
    }

    fun writeBytes(value: ByteArray) {
        writeU32(value.size.toUInt())
        writeBytesRaw(value)
    }

    fun pad(count: Int): WireWriter {
        repeat(count) { writeI8(0) }
        return this
    }

    fun writeBooleanArray(values: BooleanArray) {
        writeU32(values.size.toUInt())
        values.forEach { writeBool(it) }
    }

    fun writeByteArray(values: ByteArray) = writeBytes(values)

    fun writeShortArray(values: ShortArray) {
        writeU32(values.size.toUInt())
        val byteCount = values.size * 2
        ensureCapacity(byteCount)
        val view = buffer.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        view.position(position)
        view.asShortBuffer().put(values)
        position += byteCount
    }

    fun writeUShortArray(values: UShortArray) =
        writeShortArray(values.asShortArray())

    fun writeIntArray(values: IntArray) {
        writeU32(values.size.toUInt())
        val byteCount = values.size * 4
        ensureCapacity(byteCount)
        val view = buffer.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        view.position(position)
        view.asIntBuffer().put(values)
        position += byteCount
    }

    fun writeUIntArray(values: UIntArray) =
        writeIntArray(values.asIntArray())

    fun writeLongArray(values: LongArray) {
        writeU32(values.size.toUInt())
        val byteCount = values.size * 8
        ensureCapacity(byteCount)
        val view = buffer.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        view.position(position)
        view.asLongBuffer().put(values)
        position += byteCount
    }

    fun writeULongArray(values: ULongArray) =
        writeLongArray(values.asLongArray())

    fun writeFloatArray(values: FloatArray) {
        writeU32(values.size.toUInt())
        val byteCount = values.size * 4
        ensureCapacity(byteCount)
        val view = buffer.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        view.position(position)
        view.asFloatBuffer().put(values)
        position += byteCount
    }

    fun writeDoubleArray(values: DoubleArray) {
        writeU32(values.size.toUInt())
        val byteCount = values.size * 8
        ensureCapacity(byteCount)
        val view = buffer.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        view.position(position)
        view.asDoubleBuffer().put(values)
        position += byteCount
    }

    fun <T> writeOptionalValue(value: T?, write: (WireWriter, T) -> Unit) {
        writeOptional(value, write)
    }

    fun <T> writeSequence(value: Iterable<T>, count: Int, write: (WireWriter, T) -> Unit) {
        writeU32(count.toUInt())
        value.forEach { item -> write(this, item) }
    }

    fun <K, V> writeMap(
        value: kotlin.collections.Map<K, V>,
        writeKey: (WireWriter, K) -> Unit,
        writeValue: (WireWriter, V) -> Unit,
    ) {
        writeU32(value.size.toUInt())
        value.entries.forEach { entry ->
            writeKey(this, entry.key)
            writeValue(this, entry.value)
        }
    }

    private fun writeBytesRaw(bytes: ByteArray) {
        ensureCapacity(bytes.size)
        val view = buffer.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        view.position(position)
        view.put(bytes)
        position += bytes.size
    }

    private fun ensureCapacity(needed: Int) {
        val required = position + needed
        if (required <= buffer.capacity()) {
            return
        }
        val nextCapacity = maxOf(buffer.capacity() * 2, required)
        val next = java.nio.ByteBuffer
            .allocateDirect(nextCapacity)
            .order(java.nio.ByteOrder.LITTLE_ENDIAN)
        val source = buffer.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN)
        source.limit(position)
        source.position(0)
        next.put(source)
        buffer = next
    }

    private inline fun <T> writeOptional(value: T?, write: (WireWriter, T) -> Unit) {
        if (value == null) {
            writeU8(0u)
            return
        }
        writeU8(1u)
        write(this, value)
    }
}

private const val MAX_CACHED_WIRE_WRITER_BYTES: Int = 1024 * 1024

private class WireWriterPoolState(private val cacheSize: Int = 4) {
    private val cachedWriters: Array<WireWriter?> = arrayOfNulls(cacheSize)
    private var depth = 0

    fun acquire(requiredCapacity: Int): BorrowedWireWriter {
        val slot = depth
        depth = slot + 1
        val shouldCache = requiredCapacity <= MAX_CACHED_WIRE_WRITER_BYTES && slot < cacheSize
        val writer = if (shouldCache) {
            cachedWriters[slot] ?: WireWriter(requiredCapacity).also { cachedWriters[slot] = it }
        } else {
            WireWriter(requiredCapacity)
        }

        writer.reset(requiredCapacity)
        return BorrowedWireWriter(this, writer)
    }

    fun release() {
        depth -= 1
    }
}

private class BorrowedWireWriter(
    private val state: WireWriterPoolState,
    val writer: WireWriter,
) : AutoCloseable {
    fun bytes(): ByteArray = writer.toByteArray()

    fun directBuffer(): java.nio.ByteBuffer = writer.directBuffer()

    fun size(): Int = writer.size()

    override fun close() {
        state.release()
    }
}

private object WireWriterPool {
    private val state: ThreadLocal<WireWriterPoolState> =
        ThreadLocal.withInitial { WireWriterPoolState() }

    fun acquire(requiredCapacity: Int): BorrowedWireWriter {
        val poolState = state.get() ?: WireWriterPoolState().also { state.set(it) }
        return poolState.acquire(requiredCapacity)
    }
}

private inline fun <K, V> kotlin.collections.Map<K, V>.wireSize(
    keySize: (K) -> Int,
    valueSize: (V) -> Int,
): Int = 4 + entries.sumOf { entry -> keySize(entry.key) + valueSize(entry.value) }

private const val BOLTFFI_FUTURE_POLL_READY: Byte = 0

private class BoltFfiHandleMap<T> {
    private val next = java.util.concurrent.atomic.AtomicLong(1)
    private val values = java.util.concurrent.ConcurrentHashMap<Long, T>()

    fun insert(value: T): Long {
        val handle = next.getAndIncrement()
        values[handle] = value
        return handle
    }

    fun remove(handle: Long): T? = values.remove(handle)
}

private val boltffiContinuationMap =
    BoltFfiHandleMap<kotlinx.coroutines.CancellableContinuation<Byte>>()

private val boltffiCallbackScope =
    kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Default + kotlinx.coroutines.SupervisorJob())

private object BoltFfiAsync {
    fun resume(handle: Long, pollResult: Byte) {
        val continuation = boltffiContinuationMap.remove(handle) ?: return
        continuation.resumeWith(Result.success(pollResult))
    }
}

internal fun boltffiLaunchCallback(block: suspend () -> Unit) {
    boltffiCallbackScope.launch {
        block()
    }
}

internal suspend fun <T> boltffiCallAsync(
    createFuture: () -> Long,
    poll: (Long, Long) -> Unit,
    complete: (Long) -> T,
    free: (Long) -> Unit,
    cancel: (Long) -> Unit,
): T {
    val rustFuture = createFuture()
    try {
        var pollResult: Byte
        do {
            pollResult = kotlinx.coroutines.suspendCancellableCoroutine { continuation ->
                val continuationHandle = boltffiContinuationMap.insert(continuation)
                continuation.invokeOnCancellation {
                    if (boltffiContinuationMap.remove(continuationHandle) != null) {
                        cancel(rustFuture)
                    }
                }
                poll(rustFuture, continuationHandle)
            }
        } while (pollResult != BOLTFFI_FUTURE_POLL_READY)
        return complete(rustFuture)
    } finally {
        free(rustFuture)
    }
}

@Suppress("FunctionName")
private object Native {
    fun ensureInitialized() {}
    init {
        val androidLibrary = "pocketdesk_ffi"
        val desktopPreferredLibrary = "pocketdesk_ffi_jni"
        val desktopFallbackLibrary = "pocketdesk_ffi"
        val vmName = System.getProperty("java.vm.name").orEmpty()
        val isAndroidRuntime =
            vmName.contains("dalvik", ignoreCase = true) ||
            vmName.contains("art", ignoreCase = true)
        if (isAndroidRuntime) {
            System.loadLibrary(androidLibrary)
        } else {
            loadDesktopLibraries(desktopPreferredLibrary, desktopFallbackLibrary)
        }
    }

    @Volatile
    private var bundledLibraryDirectory: java.io.File? = null

    private fun loadDesktopLibraries(preferredLibrary: String, fallbackLibrary: String) {
        var preferredFailure = tryLoadDesktopLibrary(preferredLibrary)
        if (preferredFailure == null) {
            return
        }

        if (tryLoadDesktopLibrary(fallbackLibrary) == null) {
            preferredFailure = tryLoadDesktopLibrary(preferredLibrary)
            if (preferredFailure == null) {
                return
            }
        }

        val resources = bundledLibraryResourceCandidates(System.mapLibraryName(preferredLibrary))
        throw UnsatisfiedLinkError(
            "Could not load native library '$preferredLibrary'\n" +
                "Searched JVM resources ${resources.joinToString()} and java.library.path\n" +
                "For Kotlin Multiplatform, run boltffi pack kmp --experimental and include src/jvmMain/resources\n" +
                "For Android Kotlin bindings used on desktop, enable targets.android.kotlin.desktop_pack.enabled, " +
                "run boltffi pack android and include desktopJniLibs in the JVM resource path " +
                "or set targets.android.kotlin.desktop_pack.output to a JVM resource directory"
        ).apply { initCause(preferredFailure) }
    }

    private fun tryLoadDesktopLibrary(libraryName: String): UnsatisfiedLinkError? {
        val bundledFailure = try {
            if (loadBundledLibraryIfPresent(libraryName)) {
                return null
            }
            null
        } catch (error: UnsatisfiedLinkError) {
            error
        }
        return try {
            System.loadLibrary(libraryName)
            null
        } catch (error: UnsatisfiedLinkError) {
            bundledFailure?.apply { addSuppressed(error) } ?: error
        }
    }

    private fun loadBundledLibraryIfPresent(libraryName: String): Boolean {
        val mappedName = System.mapLibraryName(libraryName)
        for (resourcePath in bundledLibraryResourceCandidates(mappedName)) {
            Native::class.java.getResourceAsStream(resourcePath)?.use { input ->
                val extracted = extractBundledLibrary(resourcePath, input)
                System.load(extracted.absolutePath)
                return true
            }
        }
        return false
    }

    private fun extractBundledLibrary(
        resourcePath: String,
        input: java.io.InputStream,
    ): java.io.File {
        val fileName = resourcePath.substringAfterLast('/')
        val extracted = java.io.File(bundledLibraryDirectory(), fileName)
        if (!extracted.isFile) {
            java.io.FileOutputStream(extracted).use { output ->
                input.copyTo(output)
            }
            extracted.deleteOnExit()
        }
        return extracted
    }

    private fun bundledLibraryDirectory(): java.io.File {
        bundledLibraryDirectory?.let { return it }
        synchronized(this) {
            bundledLibraryDirectory?.let { return it }
            val created = java.io.File.createTempFile("boltffi-native-", "")
            if (!created.delete() || !created.mkdir()) {
                throw java.io.IOException("failed to create temp directory for bundled native extraction")
            }
            created.deleteOnExit()
            bundledLibraryDirectory = created
            return created
        }
    }

    private fun bundledLibraryResourceCandidates(mappedName: String): List<String> {
        val candidates = mutableListOf<String>()
        for (directory in desktopNativeDirectories()) {
            candidates += "/$directory/$mappedName"
            candidates += "/native/$directory/$mappedName"
        }
        candidates += "/$mappedName"
        return candidates
    }

    private fun desktopNativeDirectories(): List<String> {
        val osName = System.getProperty("os.name").orEmpty().lowercase()
        val osArch = System.getProperty("os.arch").orEmpty().lowercase()
        return when {
            (osName.contains("mac") || osName.contains("darwin")) &&
                (osArch == "aarch64" || osArch == "arm64") ->
                listOf("darwin-arm64", "darwin-aarch64")
            (osName.contains("mac") || osName.contains("darwin")) &&
                (osArch == "x86_64" || osArch == "amd64") ->
                listOf("darwin-x86_64", "darwin-x86-64")
            (osName.contains("linux")) &&
                (osArch == "x86_64" || osArch == "amd64") ->
                listOf("linux-x86_64", "linux-x86-64")
            (osName.contains("linux")) &&
                (osArch == "aarch64" || osArch == "arm64") ->
                listOf("linux-aarch64", "linux-arm64")
            (osName.contains("windows")) &&
                (osArch == "x86_64" || osArch == "amd64") ->
                listOf("windows-x86_64", "windows-x86-64", "win32-x86_64")
            (osName.contains("windows")) &&
                (osArch == "aarch64" || osArch == "arm64") ->
                listOf("windows-aarch64", "windows-arm64", "win32-arm64")
            else -> emptyList()
        }
    }
    @JvmStatic external fun boltffi_release_class_14pocketdesk_ffi11LocalEngine(handle: Long): Unit
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi11LocalEngine4send(`receiver`: Long, module: java.nio.ByteBuffer, __boltffi_module_len: Int, action: java.nio.ByteBuffer, __boltffi_action_len: Int, args_json: java.nio.ByteBuffer, __boltffi_args_json_len: Int): ByteArray?
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi11LocalEngine14unsent_history(`receiver`: Long): ByteArray?
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi11LocalEngine8snapshot(`receiver`: Long, module: java.nio.ByteBuffer, __boltffi_module_len: Int): ByteArray?
    @JvmStatic external fun boltffi_release_class_14pocketdesk_ffi12PocketClient(handle: Long): Unit
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi12PocketClient4port(`receiver`: Long): Short
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi12PocketClient4send(`receiver`: Long, module: java.nio.ByteBuffer, __boltffi_module_len: Int, action: java.nio.ByteBuffer, __boltffi_action_len: Int, args_json: java.nio.ByteBuffer, __boltffi_args_json_len: Int): ByteArray?
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi12PocketClient8snapshot(`receiver`: Long, module: java.nio.ByteBuffer, __boltffi_module_len: Int): ByteArray?
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi12PocketClient11host_now_ms(`receiver`: Long): Long
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi12PocketClient11paired_host(`receiver`: Long): ByteArray?
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi12PocketClient13begin_pairing(`receiver`: Long, invite_json: java.nio.ByteBuffer, __boltffi_invite_json_len: Int): Unit
    @JvmStatic external fun boltffi_method_class_14pocketdesk_ffi12PocketClient11forget_host(`receiver`: Long): Unit
    @JvmStatic external fun boltffi_function_14pocketdesk_ffi17generate_identity(): ByteArray?
    @JvmStatic external fun boltffi_function_14pocketdesk_ffi8plan_day(state_json: java.nio.ByteBuffer, __boltffi_state_json_len: Int, id: Long, day: java.nio.ByteBuffer, __boltffi_day_len: Int): ByteArray?
    @JvmStatic external fun boltffi_function_14pocketdesk_ffi12start_client(settings: java.nio.ByteBuffer, __boltffi_settings_len: Int, listener: Long): Long
    @JvmStatic external fun boltffi_async_function_14pocketdesk_ffi12start_client_poll(handle: Long, callback_data: Long): Byte
    @JvmStatic external fun boltffi_async_function_14pocketdesk_ffi12start_client_complete(handle: Long): Long
    @JvmStatic external fun boltffi_async_function_14pocketdesk_ffi12start_client_cancel(handle: Long): Unit
    @JvmStatic external fun boltffi_async_function_14pocketdesk_ffi12start_client_free(handle: Long): Unit
    @JvmStatic external fun boltffi_async_function_14pocketdesk_ffi12start_client_panic_message(handle: Long): ByteArray?
    @JvmStatic external fun boltffi_function_14pocketdesk_ffi11start_local(dir: java.nio.ByteBuffer, __boltffi_dir_len: Int, listener: Long): Long
    @JvmStatic external fun boltffi_function_14pocketdesk_ffi10today_view(state_json: java.nio.ByteBuffer, __boltffi_state_json_len: Int, now: java.nio.ByteBuffer, __boltffi_now_len: Int, filter: java.nio.ByteBuffer, __boltffi_filter_len: Int): ByteArray?

    @JvmStatic fun boltffiFutureContinuationCallback(handle: Long, pollResult: Byte) {
        BoltFfiAsync.resume(handle, pollResult)
    }
}


data class ClientSettings(
    val id: String,
    val name: String,
    val panelW: UInt,
    val panelH: UInt,
    val scale: Double,
    val features: List<String>,
    val identity: IdentityBlob,
    /**
     * 0 picks a free port; USB forwarding needs a fixed one.
     */
    val port: UShort,
    val host: PairedHostRecord?,
    /**
     * Invite JSON from the QR code, to start pairing right away.
     */
    val inviteJson: String?
) {
    internal fun wireSize(): Int {
        return 4 + Utf8Codec.maxBytes(this.id) + 4 + Utf8Codec.maxBytes(this.name) + 4 + 4 + 8 + 4 + this.features.sumOf { __boltffi_value_0 -> val __boltffi_size: kotlin.Int = 4 + Utf8Codec.maxBytes(__boltffi_value_0); __boltffi_size } + this.identity.wireSize() + 2 + 1 + (this.host?.let { __boltffi_value_0 -> __boltffi_value_0.wireSize() } ?: 0) + 1 + (this.inviteJson?.let { __boltffi_value_0 -> 4 + Utf8Codec.maxBytes(__boltffi_value_0) } ?: 0)
    }

    internal fun writeTo(writer: WireWriter) {
        writer.writeString(this.id)
        writer.writeString(this.name)
        writer.writeU32(this.panelW)
        writer.writeU32(this.panelH)
        writer.writeF64(this.scale)
        writer.writeSequence(this.features, this.features.size, { writer, __boltffi_value_0 -> writer.writeString(__boltffi_value_0) })
        this.identity.writeTo(writer)
        writer.writeU16(this.port)
        writer.writeOptionalValue(this.host, { writer, __boltffi_value_0 -> __boltffi_value_0.writeTo(writer) })
        writer.writeOptionalValue(this.inviteJson, { writer, __boltffi_value_0 -> writer.writeString(__boltffi_value_0) })
    }

    internal fun toByteArray(): ByteArray {
        val buffer = WireWriterPool.acquire(wireSize())
        val writer = buffer.writer
        try {
            writeTo(writer)
            return buffer.bytes()
        } finally {
            buffer.close()
        }
    }

    companion object {
        internal fun fromReader(reader: WireReader): ClientSettings {
            return ClientSettings(
                reader.readString(),
                reader.readString(),
                reader.readU32(),
                reader.readU32(),
                reader.readF64(),
                reader.readSequence({ reader -> reader.readString() }),
                IdentityBlob.fromReader(reader),
                reader.readU16(),
                reader.readOptionalValue({ reader -> PairedHostRecord.fromReader(reader) }),
                reader.readOptionalValue({ reader -> reader.readString() })
            )
        }

        internal fun fromByteArray(bytes: ByteArray): ClientSettings {
            val reader = WireReader(bytes)
            return fromReader(reader)
        }
    }
}


/**
 * The phone's TLS identity; the app stores it in the OS keystore and passes it back on every start.
 */
data class IdentityBlob(
    val cert: ByteArray,
    val key: ByteArray
) {
    internal fun wireSize(): Int {
        return 4 + this.cert.size + 4 + this.key.size
    }

    internal fun writeTo(writer: WireWriter) {
        writer.writeBytes(this.cert)
        writer.writeBytes(this.key)
    }

    internal fun toByteArray(): ByteArray {
        val buffer = WireWriterPool.acquire(wireSize())
        val writer = buffer.writer
        try {
            writeTo(writer)
            return buffer.bytes()
        } finally {
            buffer.close()
        }
    }

    companion object {
        internal fun fromReader(reader: WireReader): IdentityBlob {
            return IdentityBlob(
                reader.readBytes(),
                reader.readBytes()
            )
        }

        internal fun fromByteArray(bytes: ByteArray): IdentityBlob {
            val reader = WireReader(bytes)
            return fromReader(reader)
        }
    }
}


data class MirrorRecord(
    val rev: ULong,
    val hostNow: Long,
    val stateJson: String
) {
    internal fun wireSize(): Int {
        return 8 + 8 + 4 + Utf8Codec.maxBytes(this.stateJson)
    }

    internal fun writeTo(writer: WireWriter) {
        writer.writeU64(this.rev)
        writer.writeI64(this.hostNow)
        writer.writeString(this.stateJson)
    }

    internal fun toByteArray(): ByteArray {
        val buffer = WireWriterPool.acquire(wireSize())
        val writer = buffer.writer
        try {
            writeTo(writer)
            return buffer.bytes()
        } finally {
            buffer.close()
        }
    }

    companion object {
        internal fun fromReader(reader: WireReader): MirrorRecord {
            return MirrorRecord(
                reader.readU64(),
                reader.readI64(),
                reader.readString()
            )
        }

        internal fun fromByteArray(bytes: ByteArray): MirrorRecord {
            val reader = WireReader(bytes)
            return fromReader(reader)
        }
    }
}


data class PairedHostRecord(
    val hostId: String,
    val fp: ByteArray
) {
    internal fun wireSize(): Int {
        return 4 + Utf8Codec.maxBytes(this.hostId) + 4 + this.fp.size
    }

    internal fun writeTo(writer: WireWriter) {
        writer.writeString(this.hostId)
        writer.writeBytes(this.fp)
    }

    internal fun toByteArray(): ByteArray {
        val buffer = WireWriterPool.acquire(wireSize())
        val writer = buffer.writer
        try {
            writeTo(writer)
            return buffer.bytes()
        } finally {
            buffer.close()
        }
    }

    companion object {
        internal fun fromReader(reader: WireReader): PairedHostRecord {
            return PairedHostRecord(
                reader.readString(),
                reader.readBytes()
            )
        }

        internal fun fromByteArray(bytes: ByteArray): PairedHostRecord {
            val reader = WireReader(bytes)
            return fromReader(reader)
        }
    }
}


enum class AckCode(val value: Int) {
    DENIED(0),
    EXPIRED(1),
    UNKNOWN(2),
    BAD_ARGS(3),
    FAILED(4),
    CONFLICT(5);

    companion object {
        fun fromValue(value: Int): AckCode =
            entries.first { it.value == value }
    }
}


enum class ClientErrorKind(val value: Int) {
    INVITE_EXPIRED(0),
    LAN_FAILED(1),
    ACCEPT_FAILED(2),
    PAIR_FAILED(3),
    SESSION_ENDED(4),
    /**
     * `LocalEngine` could not write its list to disk.
     */
    SAVE_FAILED(5);

    companion object {
        fun fromValue(value: Int): ClientErrorKind =
            entries.first { it.value == value }
    }
}


sealed class ClientEvent {
    internal abstract fun wireSize(): Int

    internal abstract fun writeTo(writer: WireWriter)

    internal fun toByteArray(): ByteArray {
        val buffer = WireWriterPool.acquire(wireSize())
        val writer = buffer.writer
        try {
            writeTo(writer)
            return buffer.bytes()
        } finally {
            buffer.close()
        }
    }


    data class Connection(
        val state: dev.pocketdesk.ffi.ConnectionState
    ) : ClientEvent() {
        internal override fun wireSize(): Int {
            return 4 + 4
        }

        internal override fun writeTo(writer: WireWriter) {
            writer.writeU32(0u)
            writer.writeI32(this.state.value)
        }
    }
    data class Snapshot(
        val module: String
    ) : ClientEvent() {
        internal override fun wireSize(): Int {
            return 4 + 4 + Utf8Codec.maxBytes(this.module)
        }

        internal override fun writeTo(writer: WireWriter) {
            writer.writeU32(1u)
            writer.writeString(this.module)
        }
    }
    data class Ack(
        val cmdId: String,
        val ok: Boolean,
        val error: dev.pocketdesk.ffi.AckCode?
    ) : ClientEvent() {
        internal override fun wireSize(): Int {
            return 4 + 4 + Utf8Codec.maxBytes(this.cmdId) + 1 + 1 + (this.error?.let { __boltffi_value_0 -> 4 } ?: 0)
        }

        internal override fun writeTo(writer: WireWriter) {
            writer.writeU32(2u)
            writer.writeString(this.cmdId)
            writer.writeBool(this.ok)
            writer.writeOptionalValue(this.error, { writer, __boltffi_value_0 -> writer.writeI32(__boltffi_value_0.value) })
        }
    }
    data class Paired(
        val host: dev.pocketdesk.ffi.PairedHostRecord
    ) : ClientEvent() {
        internal override fun wireSize(): Int {
            return 4 + this.host.wireSize()
        }

        internal override fun writeTo(writer: WireWriter) {
            writer.writeU32(3u)
            this.host.writeTo(writer)
        }
    }
    /**
     * `detail` is technical English for logs; show text chosen from `kind`.
     */
    data class Error(
        val kind: dev.pocketdesk.ffi.ClientErrorKind,
        val detail: String
    ) : ClientEvent() {
        internal override fun wireSize(): Int {
            return 4 + 4 + 4 + Utf8Codec.maxBytes(this.detail)
        }

        internal override fun writeTo(writer: WireWriter) {
            writer.writeU32(4u)
            writer.writeI32(this.kind.value)
            writer.writeString(this.detail)
        }
    }

    companion object {
        internal fun fromReader(reader: WireReader): ClientEvent {
            val tag = reader.readU32()
            return when (tag) {
                0u -> Connection(dev.pocketdesk.ffi.ConnectionState.fromValue(reader.readI32()))
                1u -> Snapshot(reader.readString())
                2u -> Ack(reader.readString(), reader.readBool(), reader.readOptionalValue({ reader -> dev.pocketdesk.ffi.AckCode.fromValue(reader.readI32()) }))
                3u -> Paired(dev.pocketdesk.ffi.PairedHostRecord.fromReader(reader))
                4u -> Error(dev.pocketdesk.ffi.ClientErrorKind.fromValue(reader.readI32()), reader.readString())
                else -> throw IllegalArgumentException("unknown ClientEvent tag: $tag")
            }
        }

        internal fun fromByteArray(bytes: ByteArray): ClientEvent {
            val reader = WireReader(bytes)
            return fromReader(reader)
        }
    }
}


enum class ConnectionState(val value: Int) {
    WAITING(0),
    CONNECTED(1),
    UPDATE_REQUIRED(2);

    companion object {
        fun fromValue(value: Int): ConnectionState =
            entries.first { it.value == value }
    }
}


/**
 * Codes, not sentences: the app words each one in its own catalog (ADR 0025).
 */
sealed class FfiError : Exception() {
    internal abstract fun wireSize(): Int

    internal abstract fun writeTo(writer: WireWriter)

    internal fun toByteArray(): ByteArray {
        val buffer = WireWriterPool.acquire(wireSize())
        val writer = buffer.writer
        try {
            writeTo(writer)
            return buffer.bytes()
        } finally {
            buffer.close()
        }
    }


    data class Io(
        val detail: String
    ) : FfiError() {
        internal override fun wireSize(): Int {
            return 4 + 4 + Utf8Codec.maxBytes(this.detail)
        }

        internal override fun writeTo(writer: WireWriter) {
            writer.writeU32(0u)
            writer.writeString(this.detail)
        }
    }
    data class BadInput(
        val detail: String
    ) : FfiError() {
        internal override fun wireSize(): Int {
            return 4 + 4 + Utf8Codec.maxBytes(this.detail)
        }

        internal override fun writeTo(writer: WireWriter) {
            writer.writeU32(1u)
            writer.writeString(this.detail)
        }
    }

    companion object {
        internal fun fromReader(reader: WireReader): FfiError {
            val tag = reader.readU32()
            return when (tag) {
                0u -> Io(reader.readString())
                1u -> BadInput(reader.readString())
                else -> throw IllegalArgumentException("unknown FfiError tag: $tag")
            }
        }

        internal fun fromByteArray(bytes: ByteArray): FfiError {
            val reader = WireReader(bytes)
            return fromReader(reader)
        }
    }
}

/**
 * Implemented by the app; called from a background thread.
 */
fun interface ClientListener {
    fun onEvent(event: ClientEvent)
}

private object ClientListenerMap {
    private val map = java.util.concurrent.ConcurrentHashMap<Long, ClientListener>()
    private val counter = java.util.concurrent.atomic.AtomicLong(1L)

    fun insert(value: ClientListener): Long {
        val handle = counter.getAndAdd(2L)
        map[handle] = value
        return handle
    }

    fun get(handle: Long): ClientListener? = map[handle]

    fun remove(handle: Long): ClientListener? = map.remove(handle)

    fun clone(handle: Long): Long {
        val value = map[handle] ?: return 0L
        return insert(value)
    }
}

object ClientListenerCallbacks {
    @JvmStatic
    fun free(handle: Long) {
        ClientListenerMap.remove(handle)
    }

    @JvmStatic
    fun clone(handle: Long): Long {
        return ClientListenerMap.clone(handle)
    }

    @JvmStatic
    fun on_event(handle: Long, event: ByteArray) {
        val impl = ClientListenerMap.get(handle) ?: error("ClientListenerMap: invalid handle $handle")
        val __boltffi_event_reader = WireReader(event)
        val __boltffi_event_value = ClientEvent.fromReader(__boltffi_event_reader)
        impl.onEvent(__boltffi_event_value)
    }
}

object ClientListenerBridge {
    fun create(value: ClientListener): Long {
        return ClientListenerMap.insert(value)
    }
}

class LocalEngine internal constructor(private val __boltffi_handle: java.util.concurrent.atomic.AtomicLong) : AutoCloseable {

    override fun close() {
        val handle = __boltffi_handle.getAndSet(0L)
        if (handle != 0L) {
            Native.boltffi_release_class_14pocketdesk_ffi11LocalEngine(handle)
        }
    }

    internal fun __boltffiTakeHandle(): Long {
        val handle = __boltffi_handle.getAndSet(0L)
        check(handle != 0L) { "LocalEngine is closed" }
        return handle
    }

    internal fun boltffiHandle(): Long {
        val handle = __boltffi_handle.get()
        check(handle != 0L) { "LocalEngine is closed" }
        return handle
    }

    /**
     * Runs a command at once; `None` on success.
     */
    fun send(module: String, action: String, argsJson: String): AckCode? {
        val __boltffi_module_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(module))
        val __boltffi_module_writer = __boltffi_module_wire.writer
        __boltffi_module_writer.writeString(module)
        val __boltffi_action_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(action))
        val __boltffi_action_writer = __boltffi_action_wire.writer
        __boltffi_action_writer.writeString(action)
        val __boltffi_argsJson_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(argsJson))
        val __boltffi_argsJson_writer = __boltffi_argsJson_wire.writer
        __boltffi_argsJson_writer.writeString(argsJson)
        try {
            val __boltffi_result = Native.boltffi_method_class_14pocketdesk_ffi11LocalEngine4send(this.boltffiHandle(), __boltffi_module_wire.directBuffer(), __boltffi_module_wire.size(), __boltffi_action_wire.directBuffer(), __boltffi_action_wire.size(), __boltffi_argsJson_wire.directBuffer(), __boltffi_argsJson_wire.size()) ?: throw IllegalStateException("null buffer returned")
            val __boltffi_reader = WireReader(__boltffi_result)
            return __boltffi_reader.readOptionalValue({ __boltffi_reader -> AckCode.fromValue(__boltffi_reader.readI32()) })
        } finally {
            __boltffi_module_wire.close()
            __boltffi_action_wire.close()
            __boltffi_argsJson_wire.close()
        }
    }

    /**
     * Focus runs this phone has not pushed to a host yet, as a JSON array; empty when there is nothing to send.
     */
    fun unsentHistory(): String {
        val __boltffi_result = Native.boltffi_method_class_14pocketdesk_ffi11LocalEngine14unsent_history(this.boltffiHandle()) ?: throw IllegalStateException("null buffer returned")
        val __boltffi_reader = WireReader(__boltffi_result)
        return __boltffi_reader.readString()
    }

    fun snapshot(module: String): MirrorRecord? {
        val __boltffi_module_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(module))
        val __boltffi_module_writer = __boltffi_module_wire.writer
        __boltffi_module_writer.writeString(module)
        try {
            val __boltffi_result = Native.boltffi_method_class_14pocketdesk_ffi11LocalEngine8snapshot(this.boltffiHandle(), __boltffi_module_wire.directBuffer(), __boltffi_module_wire.size()) ?: throw IllegalStateException("null buffer returned")
            val __boltffi_reader = WireReader(__boltffi_result)
            return __boltffi_reader.readOptionalValue({ __boltffi_reader -> MirrorRecord.fromReader(__boltffi_reader) })
        } finally {
            __boltffi_module_wire.close()
        }
    }
}

class PocketClient internal constructor(private val __boltffi_handle: java.util.concurrent.atomic.AtomicLong) : AutoCloseable {

    override fun close() {
        val handle = __boltffi_handle.getAndSet(0L)
        if (handle != 0L) {
            Native.boltffi_release_class_14pocketdesk_ffi12PocketClient(handle)
        }
    }

    internal fun __boltffiTakeHandle(): Long {
        val handle = __boltffi_handle.getAndSet(0L)
        check(handle != 0L) { "PocketClient is closed" }
        return handle
    }

    internal fun boltffiHandle(): Long {
        val handle = __boltffi_handle.get()
        check(handle != 0L) { "PocketClient is closed" }
        return handle
    }

    fun port(): UShort {
        return Native.boltffi_method_class_14pocketdesk_ffi12PocketClient4port(this.boltffiHandle()).toUShort()
    }

    /**
     * Queues a command (`args_json` is a JSON value) and returns its id; it survives reconnects until acked.
     */
    fun send(module: String, action: String, argsJson: String): String {
        val __boltffi_module_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(module))
        val __boltffi_module_writer = __boltffi_module_wire.writer
        __boltffi_module_writer.writeString(module)
        val __boltffi_action_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(action))
        val __boltffi_action_writer = __boltffi_action_wire.writer
        __boltffi_action_writer.writeString(action)
        val __boltffi_argsJson_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(argsJson))
        val __boltffi_argsJson_writer = __boltffi_argsJson_wire.writer
        __boltffi_argsJson_writer.writeString(argsJson)
        try {
            val __boltffi_result = try { Native.boltffi_method_class_14pocketdesk_ffi12PocketClient4send(this.boltffiHandle(), __boltffi_module_wire.directBuffer(), __boltffi_module_wire.size(), __boltffi_action_wire.directBuffer(), __boltffi_action_wire.size(), __boltffi_argsJson_wire.directBuffer(), __boltffi_argsJson_wire.size()) } catch (__boltffi_error: BoltFfiErrorBufferException) { run { val __boltffi_error_reader = WireReader(__boltffi_error.bytes); throw FfiError.fromReader(__boltffi_error_reader) } } ?: throw IllegalStateException("null buffer returned")
            val __boltffi_reader = WireReader(__boltffi_result)
            return __boltffi_reader.readString()
        } finally {
            __boltffi_module_wire.close()
            __boltffi_action_wire.close()
            __boltffi_argsJson_wire.close()
        }
    }

    fun snapshot(module: String): MirrorRecord? {
        val __boltffi_module_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(module))
        val __boltffi_module_writer = __boltffi_module_wire.writer
        __boltffi_module_writer.writeString(module)
        try {
            val __boltffi_result = Native.boltffi_method_class_14pocketdesk_ffi12PocketClient8snapshot(this.boltffiHandle(), __boltffi_module_wire.directBuffer(), __boltffi_module_wire.size()) ?: throw IllegalStateException("null buffer returned")
            val __boltffi_reader = WireReader(__boltffi_result)
            return __boltffi_reader.readOptionalValue({ __boltffi_reader -> MirrorRecord.fromReader(__boltffi_reader) })
        } finally {
            __boltffi_module_wire.close()
        }
    }

    /**
     * Estimated host clock now in ms; timers show `endsAt − host_now_ms()`.
     */
    fun hostNowMs(): Long {
        return Native.boltffi_method_class_14pocketdesk_ffi12PocketClient11host_now_ms(this.boltffiHandle())
    }

    fun pairedHost(): PairedHostRecord? {
        val __boltffi_result = Native.boltffi_method_class_14pocketdesk_ffi12PocketClient11paired_host(this.boltffiHandle()) ?: throw IllegalStateException("null buffer returned")
        val __boltffi_reader = WireReader(__boltffi_result)
        return __boltffi_reader.readOptionalValue({ __boltffi_reader -> PairedHostRecord.fromReader(__boltffi_reader) })
    }

    fun beginPairing(inviteJson: String) {
        val __boltffi_inviteJson_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(inviteJson))
        val __boltffi_inviteJson_writer = __boltffi_inviteJson_wire.writer
        __boltffi_inviteJson_writer.writeString(inviteJson)
        try {
            try { Native.boltffi_method_class_14pocketdesk_ffi12PocketClient13begin_pairing(this.boltffiHandle(), __boltffi_inviteJson_wire.directBuffer(), __boltffi_inviteJson_wire.size()) } catch (__boltffi_error: BoltFfiErrorBufferException) { run { val __boltffi_error_reader = WireReader(__boltffi_error.bytes); throw FfiError.fromReader(__boltffi_error_reader) } }
        } finally {
            __boltffi_inviteJson_wire.close()
        }
    }

    fun forgetHost() {
        Native.boltffi_method_class_14pocketdesk_ffi12PocketClient11forget_host(this.boltffiHandle())
    }
}

fun generateIdentity(): IdentityBlob {
    val __boltffi_result = try { Native.boltffi_function_14pocketdesk_ffi17generate_identity() } catch (__boltffi_error: BoltFfiErrorBufferException) { run { val __boltffi_error_reader = WireReader(__boltffi_error.bytes); throw FfiError.fromReader(__boltffi_error_reader) } } ?: throw IllegalStateException("null buffer returned")
    val __boltffi_reader = WireReader(__boltffi_result)
    return IdentityBlob.fromReader(__boltffi_reader)
}

/**
 * The `batch` ops, as a JSON array, that put one task on `day`, or off the week without one.
 */
fun planDay(stateJson: String, id: ULong, day: String?): String {
    val __boltffi_stateJson_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(stateJson))
    val __boltffi_stateJson_writer = __boltffi_stateJson_wire.writer
    __boltffi_stateJson_writer.writeString(stateJson)
    val __boltffi_day_wire = WireWriterPool.acquire(1 + (day?.let { __boltffi_value_0 -> 4 + Utf8Codec.maxBytes(__boltffi_value_0) } ?: 0))
    val __boltffi_day_writer = __boltffi_day_wire.writer
    __boltffi_day_writer.writeOptionalValue(day, { __boltffi_day_writer, __boltffi_value_0 -> __boltffi_day_writer.writeString(__boltffi_value_0) })
    try {
        val __boltffi_result = try { Native.boltffi_function_14pocketdesk_ffi8plan_day(__boltffi_stateJson_wire.directBuffer(), __boltffi_stateJson_wire.size(), id.toLong(), __boltffi_day_wire.directBuffer(), __boltffi_day_wire.size()) } catch (__boltffi_error: BoltFfiErrorBufferException) { run { val __boltffi_error_reader = WireReader(__boltffi_error.bytes); throw FfiError.fromReader(__boltffi_error_reader) } } ?: throw IllegalStateException("null buffer returned")
        val __boltffi_reader = WireReader(__boltffi_result)
        return __boltffi_reader.readString()
    } finally {
        __boltffi_stateJson_wire.close()
        __boltffi_day_wire.close()
    }
}

suspend fun startClient(settings: ClientSettings, listener: ClientListener): PocketClient {
    return boltffiCallAsync(
        createFuture = {
            val __boltffi_settings_wire = WireWriterPool.acquire(settings.wireSize())
            val __boltffi_settings_writer = __boltffi_settings_wire.writer
            settings.writeTo(__boltffi_settings_writer)
            try {
                Native.boltffi_function_14pocketdesk_ffi12start_client(__boltffi_settings_wire.directBuffer(), __boltffi_settings_wire.size(), ClientListenerBridge.create(listener))
            } finally {
                __boltffi_settings_wire.close()
            }
        },
        poll = { future, contHandle -> Native.boltffi_async_function_14pocketdesk_ffi12start_client_poll(future, contHandle) },
        complete = { future ->
            PocketClient(java.util.concurrent.atomic.AtomicLong(try { Native.boltffi_async_function_14pocketdesk_ffi12start_client_complete(future) } catch (__boltffi_error: BoltFfiErrorBufferException) { run { val __boltffi_error_reader = WireReader(__boltffi_error.bytes); throw FfiError.fromReader(__boltffi_error_reader) } }))
        },
        free = { future -> Native.boltffi_async_function_14pocketdesk_ffi12start_client_free(future) },
        cancel = { future -> Native.boltffi_async_function_14pocketdesk_ffi12start_client_cancel(future) },
    )
}

fun startLocal(dir: String, listener: ClientListener): LocalEngine {
    val __boltffi_dir_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(dir))
    val __boltffi_dir_writer = __boltffi_dir_wire.writer
    __boltffi_dir_writer.writeString(dir)
    try {
        return LocalEngine(java.util.concurrent.atomic.AtomicLong(try { Native.boltffi_function_14pocketdesk_ffi11start_local(__boltffi_dir_wire.directBuffer(), __boltffi_dir_wire.size(), ClientListenerBridge.create(listener)) } catch (__boltffi_error: BoltFfiErrorBufferException) { run { val __boltffi_error_reader = WireReader(__boltffi_error.bytes); throw FfiError.fromReader(__boltffi_error_reader) } }))
    } finally {
        __boltffi_dir_wire.close()
    }
}

/**
 * Today and Week for a `focus` snapshot, on this phone's clock (ADR 0032); works offline.
 * `now` is local `yyyy-MM-ddTHH:mm`, `filter` is `auto`, `all`, `office` or `home`.
 */
fun todayView(stateJson: String, now: String, filter: String): String {
    val __boltffi_stateJson_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(stateJson))
    val __boltffi_stateJson_writer = __boltffi_stateJson_wire.writer
    __boltffi_stateJson_writer.writeString(stateJson)
    val __boltffi_now_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(now))
    val __boltffi_now_writer = __boltffi_now_wire.writer
    __boltffi_now_writer.writeString(now)
    val __boltffi_filter_wire = WireWriterPool.acquire(4 + Utf8Codec.maxBytes(filter))
    val __boltffi_filter_writer = __boltffi_filter_wire.writer
    __boltffi_filter_writer.writeString(filter)
    try {
        val __boltffi_result = try { Native.boltffi_function_14pocketdesk_ffi10today_view(__boltffi_stateJson_wire.directBuffer(), __boltffi_stateJson_wire.size(), __boltffi_now_wire.directBuffer(), __boltffi_now_wire.size(), __boltffi_filter_wire.directBuffer(), __boltffi_filter_wire.size()) } catch (__boltffi_error: BoltFfiErrorBufferException) { run { val __boltffi_error_reader = WireReader(__boltffi_error.bytes); throw FfiError.fromReader(__boltffi_error_reader) } } ?: throw IllegalStateException("null buffer returned")
        val __boltffi_reader = WireReader(__boltffi_result)
        return __boltffi_reader.readString()
    } finally {
        __boltffi_stateJson_wire.close()
        __boltffi_now_wire.close()
        __boltffi_filter_wire.close()
    }
}