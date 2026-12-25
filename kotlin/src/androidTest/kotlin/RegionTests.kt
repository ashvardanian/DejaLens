/*
 *  @file kotlin/src/androidTest/kotlin/RegionTests.kt
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief Checks on a device how a photo is cut into regions.
 *
 *  It needs a phone or an emulator, as `Rect` does nothing in the tests on the computer. The sizes
 *  are those of a 12 megapixel photo and of a single pixel, where rounding matters most.
 */

package com.ashvardanian.dejalens

import android.graphics.Rect
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RegionTests {
    @Test
    fun regionsStayInsideAndReachEveryCorner() {
        for ((width, height) in listOf(3024 to 4032, 1 to 1)) {
            val whole = Rect(0, 0, width, height)
            val regions = regions(width, height)
            assertEquals(5, regions.size)
            assertEquals(whole, regions.first())
            assertTrue(regions.all { whole.contains(it) && !it.isEmpty })
            assertEquals(whole, Rect().apply { regions.drop(1).forEach { union(it) } })
        }
    }
}
