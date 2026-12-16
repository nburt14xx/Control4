package dev.shieldbridge

import org.junit.Assert.assertEquals
import org.junit.Test

class ArtCacheTest {
    @Test fun smallPictureIsNotSampled() {
        assertEquals(1, ArtCache.sampleSize(400, 225, 720))
        assertEquals(1, ArtCache.sampleSize(1280, 720, 720))
    }

    @Test fun hugePictureIsSampledButStaysAboveMax() {
        assertEquals(4, ArtCache.sampleSize(3840, 2160, 720))   // 960 x 540 decoded
        assertEquals(2, ArtCache.sampleSize(1920, 1080, 720))   // 960 x 540
        assertEquals(2, ArtCache.sampleSize(1000, 1500, 720))   // 500 x 750
    }

    @Test fun fitSizeKeepsAspectAndNeverGrows() {
        assertEquals(Pair(720, 405), ArtCache.fitSize(960, 540, 720))
        assertEquals(Pair(480, 720), ArtCache.fitSize(500, 750, 720))
        assertEquals(Pair(342, 192), ArtCache.fitSize(342, 192, 720))
    }
}
