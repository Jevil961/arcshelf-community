package com.arcshelf.community;

import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import static org.junit.Assert.*;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = {24, 28, 36})
public class RuleScriptServiceTest {
    private Object evaluate(String code, String document) throws Exception {
        JSONObject request = new JSONObject().put("script", code).put("result", document)
                .put("baseUrl", "https://example.com/").put("key", "故事").put("page", 2);
        JSONObject response = new JSONObject(RuleScriptService.evaluate(request));
        assertTrue(response.getBoolean("ok"));
        return response.get("value");
    }
    @Test public void pureTransformsAndTemplates() throws Exception {
        assertEquals("故事:2:VALUE", evaluate("key+':'+page+':'+result.toUpperCase()", "value"));
        assertEquals("你好", evaluate("java.base64Decode(java.base64Encode(result))", "你好"));
    }
    @Test public void cssHelpersAndListInterface() throws Exception {
        assertEquals("2:/a:/b", evaluate("var a=java.getStringList('a@href'); a.size()+':'+a.get(0)+':'+a.get(1)",
                "<a href='/a'>A</a><a href='/b'>B</a>"));
        assertEquals("<a href=\"/a\">A</a>", evaluate("java.getString('a@outerHtml')", "<a href='/a'>A</a>"));
    }
    @Test public void noJavaFileNetworkOrAndroidBridge() throws Exception {
        assertEquals("undefined:undefined:undefined:undefined:undefined:undefined", evaluate(
                "typeof Packages+':'+typeof JavaAdapter+':'+typeof importClass+':'+typeof java.lang+':'+typeof android+':'+typeof fetch", ""));
        assertEquals("blocked", evaluate("try { java.getString.constructor('return this')().Packages; 'unexpected' } catch(e) { 'blocked' }", ""));
    }
    @Test(timeout=8000) public void infiniteLoopHasDeadline() throws Exception {
        long start=System.nanoTime();
        try { evaluate("while(true){}", ""); fail("unbounded script"); }
        catch (Error expected) { assertTrue(expected.getMessage().contains("时限")); }
        assertTrue((System.nanoTime()-start)/1000000 < 7000);
        assertEquals("ok",evaluate("'ok'", ""));
    }
    @Test public void oversizedScriptRejectedBeforeExecution() throws Exception {
        try { evaluate(new String(new char[65537]).replace('\0', ' '), ""); fail("accepted oversized script"); }
        catch(IllegalArgumentException expected) { assertTrue(expected.getMessage().contains("64 KiB")); }
    }
}
