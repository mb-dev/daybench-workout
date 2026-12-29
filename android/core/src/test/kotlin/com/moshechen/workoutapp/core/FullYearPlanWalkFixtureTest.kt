package com.moshechen.workoutapp.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class FullYearPlanWalkFixtureTest {
    private val json = Json { ignoreUnknownKeys = true }

    @Test
    fun fullYearPlanWalkCoversEveryTrainingDayInFiftyThreeWeeks() {
        val root = fullYearFixture()
        val records = root["records"]!!.jsonArray

        assertEquals("full-year-plan-walk", root["name"]!!.jsonPrimitive.content)
        assertEquals("2026-01-05", root["anchorDate"]!!.jsonPrimitive.content)
        assertEquals(371, root["totalDays"]!!.jsonPrimitive.int)
        assertEquals(371, records.size)
        assertEquals(53, records.count { it.jsonObject["weekdayID"]!!.jsonPrimitive.content == "sunday" })
        assertEquals(53, records.count { it.jsonObject["weekdayID"]!!.jsonPrimitive.content == "monday" })
    }

    @Test
    fun fullYearPlanWalkIncludesTestWeeksDeloadsAndRotatingMondayVariants() {
        val records = fullYearFixture()["records"]!!.jsonArray.map { it.jsonObject }
        val testWeeks = records
            .filter { it["position"]!!.jsonObject["isTestWeek"]!!.jsonPrimitive.boolean }
            .mapTo(mutableSetOf()) { it["position"]!!.jsonObject["absoluteWave"]!!.jsonPrimitive.int }
        val deloadWeeks = records
            .filter { it["position"]!!.jsonObject["isMobilityDeloadWeek"]!!.jsonPrimitive.boolean }
            .mapTo(mutableSetOf()) { it["position"]!!.jsonObject["absoluteWave"]!!.jsonPrimitive.int }

        assertEquals(4, testWeeks.size)
        assertTrue(deloadWeeks.isNotEmpty())

        val mondayVariants = records
            .filter { it["weekdayID"]!!.jsonPrimitive.content == "monday" }
            .map { it["firstStationExerciseID"]!!.jsonPrimitive.content }
        val expectedCycle = listOf("bb-landmine-squat", "bb-goblet-squat", "bb-hack-squat")

        assertEquals(53, mondayVariants.size)
        for ((index, exerciseID) in mondayVariants.withIndex()) {
            val absoluteWave = index / 3
            assertEquals(expectedCycle[absoluteWave % expectedCycle.size], exerciseID)
        }
        assertTrue(mondayVariants.toSet().size > 1)
    }

    @Test
    fun fullYearPlanWalkKeepsScheduleAndPlanIdentityAligned() {
        val records = fullYearFixture()["records"]!!.jsonArray.map { it.jsonObject }

        for (record in records) {
            assertEquals(record["weekdayID"]!!.jsonPrimitive.content, record["dayID"]!!.jsonPrimitive.content)
            assertTrue(record["itemCount"]!!.jsonPrimitive.int > 0)
            assertTrue(record["lineupNames"]!!.jsonArray.isNotEmpty())
        }
    }

    private fun fullYearFixture() =
        json.parseToJsonElement(
            File(SharedContractPaths.yearFixtures(), "full-year-plan-walk.json").readText()
        ).jsonObject
}
