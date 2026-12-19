package com.ardia.browser.android

import android.content.Intent
import com.ardia.appmodel.SystemLink
import com.ardia.browser.android.share.PhoneShareActivity
import com.ardia.browser.android.share.ShareSheetModel
import com.ardia.browser.android.share.SharedPage
import com.ardia.browser.android.system.SystemDevice
import com.ardia.browser.android.system.SystemShareSpace
import com.ardia.browser.android.system.SystemSnapshot
import com.ardia.phone.LinkKey
import com.ardia.phone.PhoneSystemLinks
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
@OptIn(ExperimentalCoroutinesApi::class)
class ShareSheetTest {
    private val mac = SystemDevice("mac-1", "MacBook Pro", SystemDevice.MAC)
    private val synced = SystemSnapshot(isSyncEnabled = true, sendTargets = listOf(mac))

    @Test
    fun aSharedLinkKeepsItsSubjectAsTheTitle() {
        val page = SharedPage.from("https://en.wikipedia.org/wiki/Lisbon", "Lisbon - Wikipedia")
        assertEquals("https://en.wikipedia.org/wiki/Lisbon", page.url)
        assertEquals("Lisbon - Wikipedia", page.displayTitle)
        assertEquals("en.wikipedia.org", page.host)
    }

    @Test
    fun aLinkInsideTextIsFoundAndTheTextBecomesTheTitle() {
        val page = SharedPage.from("Look at this: https://www.swift.org/blog/.", null)
        assertEquals("https://www.swift.org/blog/", page.url)
        assertEquals("Look at this: https://www.swift.org/blog/.", page.title)
    }

    @Test
    fun aBareLinkHasNoTitleAndFallsBackToItsHost() {
        val page = SharedPage.from("https://www.swift.org/", "https://www.swift.org/")
        assertEquals("", page.title)
        assertEquals("swift.org", page.displayTitle)
    }

    @Test
    fun plainTextSearchesAndOffersNoSending() {
        val opened = ArrayList<String>()
        val model = model(SharedPage.from("best tapas in lisbon", null), synced, opened)
        assertFalse(model.opensPage)
        assertTrue(model.sendTargets.isEmpty())
        model.openInArdia()
        assertEquals(listOf("ardia://search?q=best%20tapas%20in%20lisbon"), opened)
    }

    @Test
    fun theShareActivitySendsATrustedSearchToArdia() {
        val words = "best tapas in lisbon"
        val intent = shareText(words)
        val key = LinkKey.of(RuntimeEnvironment.getApplication())
        assertTrue(LinkKey.matches(intent.getStringExtra(LinkKey.EXTRA), key))
        assertEquals(mapOf("kind" to "search", "query" to words, "source" to "extension"), trustedLink(intent, key))
    }

    @Test
    fun aLongSharedSearchFitsTheIntakeLimitAfterEncodingAndSigning() {
        val intent = shareText("界".repeat(4_000))
        val uri = requireNotNull(intent.dataString)
        assertTrue(uri.toByteArray(Charsets.UTF_8).size < PhoneSystemLinks.LONGEST_LINK)
        val result = trustedLink(intent, LinkKey.of(RuntimeEnvironment.getApplication()))
        assertEquals("extension", result?.get("source"))
        assertEquals("界".repeat(2_048), result?.get("query"))
    }

    private fun shareText(text: String): Intent {
        val context = RuntimeEnvironment.getApplication()
        val shared = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        ShareSheetModel(
            PhoneShareActivity.sharedPage(shared), synced, TestScope(),
            { PhoneShareActivity.openInMain(context, it) }, { _, _, _ -> true }, {}, {},
        ).openInArdia()
        return requireNotNull(shadowOf(context).nextStartedActivity)
    }

    private fun trustedLink(intent: Intent, key: String?): Map<String, Any?>? {
        PhoneSystemLinks.trustLinksSignedWith(key)
        return try {
            PhoneSystemLinks.link(intent)
        } finally {
            PhoneSystemLinks.trustLinksSignedWith(null)
        }
    }

    @Test
    fun aPageOpensThroughTheOpenLink() {
        val opened = ArrayList<String>()
        model(SharedPage.from("https://example.com/a?b=1", null), synced, opened).openInArdia()
        assertEquals("ardia://open?url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1", opened.single())
    }

    @Test
    fun aPageWhoseEncodedLinkExceedsTheIntakeLimitOpensWithItsRawUrl() {
        val context = RuntimeEnvironment.getApplication()
        val url = "https://example.com/?x=" + "&".repeat(12_000) + "z"
        assertTrue(PhoneSystemLinks.fitsLink(url))
        assertFalse(PhoneSystemLinks.fitsLink(SystemLink.Open(url).uri))

        val intent = shareText(url)
        val key = LinkKey.of(context)
        assertEquals(url, intent.dataString)
        assertTrue(LinkKey.matches(intent.getStringExtra(LinkKey.EXTRA), key))
        assertEquals(mapOf("kind" to "open", "url" to url, "source" to "extension"), trustedLink(intent, key))
        val unsigned = Intent(intent).apply { removeExtra(LinkKey.EXTRA) }
        assertEquals(mapOf("kind" to "open", "url" to url, "source" to "web"), trustedLink(unsigned, key))
    }

    @Test
    fun sendTargetsAppearOnlyWithSyncOnAndAPage() {
        val page = SharedPage.from("https://example.com", null)
        assertEquals(listOf(mac), model(page, synced).sendTargets)
        assertTrue(model(page, SystemSnapshot.empty).sendTargets.isEmpty())
        assertTrue(model(page, SystemSnapshot.empty).offersSyncHint)
        assertFalse(model(page, synced).offersSyncHint)
    }

    @Test
    fun aBuildThatDoesNotOfferSyncNeverOffersSendOrTheSyncHint() {
        val page = SharedPage.from("https://example.com", null)
        val hidden = { snapshot: SystemSnapshot -> ShareSheetModel(page, snapshot, TestScope(), { true }, { _, _, _ -> true }, {}, {}, syncOffered = false) }
        assertTrue("a connected phone still gets no Send to Your Mac", hidden(synced).sendTargets.isEmpty())
        assertFalse(hidden(synced).offersSyncHint)
        assertFalse("nor the hint to turn sync on", hidden(SystemSnapshot.empty).offersSyncHint)
        assertTrue("Open in Ardia stays", hidden(synced).opensPage)
    }

    @Test
    fun nothingSharedHasNoContent() {
        val page = SharedPage.from("   ", null)
        assertNull(page.url)
        assertFalse(model(page, synced).hasContent)
    }

    @Test
    fun changingSpaceSendsToTheChosenSpace() {
        val scope = TestScope()
        val snapshot = synced.copy(selectedSpaceId = "home", shareSpaces = listOf(
            SystemShareSpace("home", "Home", listOf(mac)),
            SystemShareSpace("work", "Work", listOf(mac)),
        ))
        val sent = mutableListOf<String?>()
        val model = ShareSheetModel(SharedPage.from("https://example.com", null), snapshot, scope,
            { true }, { _, _, space -> sent.add(space) }, {}, {})
        assertEquals("home", model.selectedSpaceId)
        model.selectSpace("work")
        model.send(mac)
        scope.runCurrent()
        assertEquals(listOf("work"), sent)
    }

    @Test
    fun sendingConfirmsThenFinishes() {
        val scope = TestScope(StandardTestDispatcher())
        var finished = 0
        val model = ShareSheetModel(SharedPage.from("https://example.com", "Example"), synced, scope, { true }, { _, _, _ -> true }, { finished++ }, {})
        model.send(mac)
        assertEquals(ShareSheetModel.Phase.Sending(mac), model.phase)
        scope.runCurrent()
        assertEquals(ShareSheetModel.Phase.Done(ShareSheetModel.Message.Sent("MacBook Pro"), true), model.phase)
        assertEquals(1, model.completions)
        scope.advanceTimeBy(ShareSheetModel.CONFIRMATION_DELAY_MILLIS + 1)
        assertEquals(1, finished)
    }

    @Test
    fun aFailedSendSaysSoAndCountsAFailure() {
        val scope = TestScope(StandardTestDispatcher())
        val model = ShareSheetModel(SharedPage.from("https://example.com", null), synced, scope, { true }, { _, _, _ -> false }, {}, {})
        model.send(mac)
        scope.runCurrent()
        assertEquals(ShareSheetModel.Phase.Done(ShareSheetModel.Message.CouldNotSend("MacBook Pro"), false), model.phase)
        assertEquals(1, model.failures)
    }

    private fun model(page: SharedPage, snapshot: SystemSnapshot, opened: MutableList<String> = ArrayList()) =
        ShareSheetModel(page, snapshot, TestScope(), { opened.add(it.uri); true }, { _, _, _ -> true }, {}, {})
}
