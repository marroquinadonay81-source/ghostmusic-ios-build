package com.ghost.ghost_music

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class GhostWidgetLayoutTest {
    @Test
    fun compactSizesUseTheUpdatedHeightThreshold() {
        for (width in listOf(250, 339, 340, 430)) {
            assertEquals(GhostWidgetLayout.COMPACT_SMALL, GhostWidgetLayout.forSize(width, 56))
            assertEquals(GhostWidgetLayout.COMPACT_SMALL, GhostWidgetLayout.forSize(width, 71))
            assertEquals(GhostWidgetLayout.COMPACT_SMALL, GhostWidgetLayout.forSize(width, 79))
            assertEquals(GhostWidgetLayout.COMPACT, GhostWidgetLayout.forSize(width, 80))
            assertEquals(GhostWidgetLayout.COMPACT, GhostWidgetLayout.forSize(width, 149))
        }
    }

    @Test
    fun tallWidgetsUseSeparateMetadataEvenWhenNarrow() {
        assertEquals(GhostWidgetLayout.LARGE, GhostWidgetLayout.forSize(250, 150))
        assertEquals(GhostWidgetLayout.LARGE, GhostWidgetLayout.forSize(430, 164))
        assertEquals(GhostWidgetLayout.LARGE, GhostWidgetLayout.forSize(339, 165))
        assertEquals(GhostWidgetLayout.LARGE, GhostWidgetLayout.forSize(250, 320))
        assertEquals(GhostWidgetLayout.EXPANDED, GhostWidgetLayout.forSize(340, 165))
        assertEquals(GhostWidgetLayout.EXPANDED, GhostWidgetLayout.forSize(430, 220))
        assertEquals(GhostWidgetLayout.EXPANDED, GhostWidgetLayout.forSize(430, 249))
        assertEquals(GhostWidgetLayout.QUEUE, GhostWidgetLayout.forSize(340, 250))
        assertEquals(GhostWidgetLayout.QUEUE, GhostWidgetLayout.forSize(430, 320))
    }

    @Test
    fun onlyLargeVariantsShowThreeMetadataLines() {
        assertFalse(GhostWidgetLayout.COMPACT_SMALL.hasSeparateMetadata)
        assertFalse(GhostWidgetLayout.COMPACT.hasSeparateMetadata)
        assertTrue(GhostWidgetLayout.LARGE.hasSeparateMetadata)
        assertTrue(GhostWidgetLayout.EXPANDED.hasSeparateMetadata)
        assertTrue(GhostWidgetLayout.QUEUE.hasSeparateMetadata)
    }
}
