package dev.shieldbridge

import android.content.Context
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.mockito.Mockito
import java.io.File
import java.nio.file.Files

class PlaylistsTest {

    private lateinit var dir: File
    private lateinit var ctx: Context

    @Before fun setUp() {
        dir = Files.createTempDirectory("pl").toFile()
        ctx = Mockito.mock(Context::class.java)
        Mockito.`when`(ctx.filesDir).thenReturn(dir)
        Playlists.resetForTests()
    }

    @After fun tearDown() {
        dir.deleteRecursively()
    }

    private fun item(title: String, uri: String = "https://www.netflix.com/title/$title") =
        Playlists.Item.fromJson(JSONObject().put("title", title).put("uri", uri).put("package", "com.netflix.ninja").put("app", "Netflix"), false)!!

    @Test fun createAddMoveRemoveAndPersist() {
        val p = Playlists.create(ctx, "  Friday   night ")
        assertEquals("Friday night", p.name)
        val a = Playlists.add(ctx, p.id, item("a")).second
        val b = Playlists.add(ctx, p.id, item("b")).second
        val c = Playlists.add(ctx, p.id, item("c"), position = 0).second
        assertEquals(listOf("c", "a", "b"), Playlists.get(ctx, p.id)!!.items.map { it.title })
        Playlists.move(ctx, p.id, c.id, to = 2, delta = null)
        assertEquals(listOf("a", "b", "c"), Playlists.get(ctx, p.id)!!.items.map { it.title })
        Playlists.move(ctx, p.id, a.id, to = null, delta = 1)
        assertEquals(listOf("b", "a", "c"), Playlists.get(ctx, p.id)!!.items.map { it.title })
        Playlists.remove(ctx, p.id, b.id)

        // a fresh process reads the same thing back from the file
        Playlists.resetForTests()
        val again = Playlists.get(ctx, p.id)!!
        assertEquals(listOf("a", "c"), again.items.map { it.title })
        assertEquals(a.id, again.items[0].id)
        assertEquals("https://www.netflix.com/title/a", again.items[0].url)
        assertEquals("", again.items[0].intentUri)
    }

    @Test fun uriGoesToTheRightField() {
        val i = item("x", "intent://www.hulu.com/watch/1#Intent;package=com.hulu.livingroomplus;end")
        assertTrue(i.intentUri.startsWith("intent:"))
        assertEquals("", i.url)
        assertEquals(i.intentUri, i.toJson().getString("uri"))
    }

    @Test fun nothingLaunchableIsRefused() {
        assertNull(Playlists.Item.fromJson(JSONObject().put("title", "no link"), false))
        assertNotNull(Playlists.Item.fromJson(JSONObject().put("title", "app only").put("package", "com.plexapp.android"), false))
    }

    @Test fun duplicateNamesGetANumber() {
        Playlists.create(ctx, "Kids")
        assertEquals("kids 2", Playlists.create(ctx, "kids").name)
        assertEquals("Playlist", Playlists.create(ctx, "   ").name)
    }

    @Test fun failedChangeLeavesNothingBehind() {
        val p = Playlists.create(ctx, "A")
        try {
            Playlists.remove(ctx, p.id, "nope")
        } catch (e: Playlists.Failure) {
        }
        try {
            Playlists.rename(ctx, "missing", "B")
        } catch (e: Playlists.Failure) {
        }
        assertEquals(listOf("A"), Playlists.all(ctx).map { it.name })
    }

    @Test fun exportImportRoundTrip() {
        val p = Playlists.create(ctx, "Movies")
        Playlists.add(ctx, p.id, item("m1"))
        val backup = Playlists.export(ctx)
        Playlists.delete(ctx, p.id)
        Playlists.create(ctx, "Other")
        assertEquals(1, Playlists.import(ctx, JSONObject(backup.toString()), replace = false))
        assertEquals(setOf("Movies", "Other"), Playlists.all(ctx).map { it.name }.toSet())
        Playlists.import(ctx, backup, replace = true)
        assertEquals(listOf("Movies"), Playlists.all(ctx).map { it.name })
        assertEquals("m1", Playlists.all(ctx)[0].items[0].title)
    }

    @Test fun brokenFileIsKeptAsideAndListStartsEmpty() {
        File(dir, "playlists.json").writeText("{not json")
        assertEquals(0, Playlists.all(ctx).size)
        assertTrue(dir.listFiles()!!.any { it.name.startsWith("playlists.json.broken-") })
    }
}
