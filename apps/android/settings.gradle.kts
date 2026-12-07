pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
        ivy("https://github.com/quannh287/pocketdesk/releases/download/") {
            patternLayout { artifact("core-ffi-v[revision]/[artifact]-[revision].[ext]") }
            metadataSources { artifact() }
            content { includeGroup("dev.pocketdesk") }
        }
    }
}
rootProject.name = "PocketDesk"
include(":app", ":core-ffi")
