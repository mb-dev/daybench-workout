package com.moshechen.workoutapp.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertTrue
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

class SharedContractPathsTest {
    private val json = Json {
        ignoreUnknownKeys = true
    }

    /** The made-up content the Swift tests plan from, and so the golden files. */
    private fun madeUpDefinitions(repoRoot: File) =
        File(repoRoot, "WorkoutCore/Tests/Fixtures/content/definitions")

    @Test
    fun sharedContentAndFixtureDirectoriesAreVisible() {
        val repoRoot = SharedContractPaths.repoRoot()
        assertTrue(SharedContractPaths.contentPrograms(repoRoot).isDirectory)
        assertTrue(SharedContractPaths.contentPacks(repoRoot).isDirectory)
        assertTrue(File(madeUpDefinitions(repoRoot), "programs").isDirectory)
        assertTrue(File(madeUpDefinitions(repoRoot), "packs").isDirectory)
        assertTrue(SharedContractPaths.planFixtures(repoRoot).jsonCount() >= 70)
        assertTrue(SharedContractPaths.targetFixtures(repoRoot).jsonCount() >= 10)
        assertTrue(SharedContractPaths.scoringFixtures(repoRoot).jsonCount() >= 8)
    }

    @Test
    fun bundledProgramAndExercisePacksAreReadableJson() {
        val repoRoot = SharedContractPaths.repoRoot()
        val programNames = SharedContractPaths.contentPrograms(repoRoot).jsonNames()
        val packNames = SharedContractPaths.contentPacks(repoRoot).jsonNames()

        assertTrue(programNames.contains("bodybuilding-starter.json"))
        assertTrue(packNames.contains("exercises-core.json"))
        assertTrue(File(madeUpDefinitions(repoRoot), "packs").jsonNames().contains("practice-drills.json"))

        val program = json.parseToJsonElement(
            File(madeUpDefinitions(repoRoot), "programs/practice-week.json").readText()
        ).jsonObject
        assertEquals(1, program["schema_version"]?.jsonPrimitive?.double?.toInt())
        assertEquals("practice-week", program["id"]?.jsonPrimitive?.content)
    }

    @Test
    fun planFixtureContractIsReadable() {
        val repoRoot = SharedContractPaths.repoRoot()
        val mondayWave0 = json.parseToJsonElement(
            File(SharedContractPaths.planFixtures(repoRoot), "monday-wave0.json").readText()
        ).jsonObject

        assertEquals("monday", mondayWave0["dayID"]?.jsonPrimitive?.content)
        assertTrue(mondayWave0["items"]?.jsonArray?.isNotEmpty() == true)
    }

    @Test
    fun targetAndRampFixtureContractsAreReadable() {
        val repoRoot = SharedContractPaths.repoRoot()
        val target = json.parseToJsonElement(
            File(SharedContractPaths.targetFixtures(repoRoot), "ranged-effort-within-range.json").readText()
        ).jsonObject
        val expectedTarget = target["expected"]!!.jsonObject

        assertEquals("ranged-effort-within-range", target["name"]?.jsonPrimitive?.content)
        assertEquals(50.0, expectedTarget["loadValue"]!!.jsonPrimitive.double, 0.001)
        assertEquals(9.0, expectedTarget["effortValue"]!!.jsonPrimitive.double, 0.001)
        assertEquals("doubleProgression", expectedTarget["source"]!!.jsonPrimitive.content)
        assertEquals("beat 50×9", expectedTarget["displayText"]!!.jsonPrimitive.content)

        val ramp = json.parseToJsonElement(
            File(SharedContractPaths.targetFixtures(repoRoot), "ramp-loads-rounded.json").readText()
        ).jsonObject
        val expectedRamp = ramp["expected"]!!.jsonObject
        assertEquals(60.0, expectedRamp["half"]!!.jsonPrimitive.double, 0.001)
        assertEquals(85.0, expectedRamp["threeQuarter"]!!.jsonPrimitive.double, 0.001)
    }

    @Test
    fun scoringFixtureContractIsReadable() {
        val repoRoot = SharedContractPaths.repoRoot()
        val scoring = json.parseToJsonElement(
            File(SharedContractPaths.scoringFixtures(repoRoot), "assisted-dip-assistance.json").readText()
        ).jsonObject
        val expected = scoring["expected"]!!.jsonObject

        assertEquals("assisted-dip-assistance", scoring["name"]?.jsonPrimitive?.content)
        assertEquals(true, expected["contributesToRelativeStrengthProgress"]!!.jsonPrimitive.boolean)
        assertEquals(false, expected["contributesToStrengthProgress"]!!.jsonPrimitive.boolean)
        assertEquals(25.0, expected["assistanceLoadKg"]!!.jsonPrimitive.double, 0.001)
        assertEquals(55.0, expected["relativeStrengthLoadKg"]!!.jsonPrimitive.double, 0.001)
        assertEquals("assist 25 kg x 8 reps", expected["resultDisplay"]!!.jsonPrimitive.content)
    }

    private fun File.jsonCount(): Int =
        listFiles { file -> file.extension == "json" }?.size ?: 0

    private fun File.jsonNames(): Set<String> =
        listFiles { file -> file.extension == "json" }?.mapTo(mutableSetOf()) { it.name } ?: emptySet()
}
