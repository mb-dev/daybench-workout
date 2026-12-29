package com.moshechen.workoutapp.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class DayPlanFixtureParityTest {
    private val json = Json { ignoreUnknownKeys = true }

    @Test
    fun goldenPlanMatrixCoversEveryDayAndPositionCase() {
        val planDir = SharedContractPaths.planFixtures()
        val files = planDir.listFiles { file -> file.extension == "json" }.orEmpty()
        val names = files.mapTo(mutableSetOf()) { it.nameWithoutExtension }
        val weekdays = listOf("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
        val cases = listOf(
            "wave0",
            "wave1",
            "wave2",
            "wave3",
            "wave4",
            "wave5",
            "wave6",
            "wave7",
            "deload-week6",
            "test-week12",
            "wave2-offsets"
        )

        assertEquals(77, files.size)
        for (weekday in weekdays) {
            for (caseName in cases) {
                assertTrue(names.contains("$weekday-$caseName"))
            }
        }
    }

    @Test
    fun everyGoldenPlanHasRenderableItemsAndStableDayIdentity() {
        val planDir = SharedContractPaths.planFixtures()
        val files = planDir.listFiles { file -> file.extension == "json" }.orEmpty()

        for (file in files) {
            val root = json.parseToJsonElement(file.readText()).jsonObject
            val dayID = root["dayID"]!!.jsonPrimitive.content
            val items = root["items"]!!.jsonArray

            assertTrue(file.name.startsWith(dayID))
            assertTrue("${file.name} should have planned items", items.isNotEmpty())
            assertTrue("${file.name} should have a category", root["category"]!!.jsonPrimitive.content.isNotBlank())
            assertTrue("${file.name} should have a day name", root["dayName"]!!.jsonPrimitive.content.isNotBlank())
        }
    }
}
