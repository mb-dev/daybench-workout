package com.moshechen.workoutapp.core

import java.io.File

object SharedContractPaths {
    fun repoRoot(): File {
        val configured = System.getProperty("workout.repoRoot")
        return File(configured ?: ".").canonicalFile
    }

    fun contentPrograms(repoRoot: File = repoRoot()): File =
        File(repoRoot, "content/programs")

    fun contentPacks(repoRoot: File = repoRoot()): File =
        File(repoRoot, "content/packs")

    fun planFixtures(repoRoot: File = repoRoot()): File =
        File(repoRoot, "WorkoutCore/Tests/WorkoutCoreTests/Fixtures/plans")

    fun targetFixtures(repoRoot: File = repoRoot()): File =
        File(repoRoot, "WorkoutCore/Tests/WorkoutCoreTests/Fixtures/targets")

    fun scoringFixtures(repoRoot: File = repoRoot()): File =
        File(repoRoot, "WorkoutCore/Tests/WorkoutCoreTests/Fixtures/scoring")

    fun yearFixtures(repoRoot: File = repoRoot()): File =
        File(repoRoot, "WorkoutCore/Tests/WorkoutCoreTests/Fixtures/year")
}
