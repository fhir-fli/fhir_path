import org.hl7.fhir.r5.fhirpath.*;
import org.hl7.fhir.r5.context.*;
import org.hl7.fhir.utilities.npm.*;
import org.hl7.fhir.convertors.loaders.loaderR5.*;
import java.nio.file.*;
import java.util.*;
/** check() with R4B definitions, loaded the way the validator loads them
 *  (R4BToR5Loader into the R5 engine). args: corpus [context type]. */
public class Ck4 {
  public static void main(String[] a) throws Exception {
    NpmPackage npm = NpmPackage.fromFolder(System.getProperty("user.home") + "/.fhir/packages/hl7.fhir.r4b.core#4.3.0");
    R4BToR5Loader loader = new R4BToR5Loader(new HashSet<>(Arrays.asList("CodeSystem", "ValueSet", "StructureDefinition")), new NullLoaderKnowledgeProviderR5(), null);
    SimpleWorkerContext ctx = new SimpleWorkerContext.SimpleWorkerContextBuilder().withAllowLoadingDuplicates(true).fromPackage(npm, loader, true);
    FHIRPathEngine e = new FHIRPathEngine(ctx);
    String type = a.length > 1 ? a[1] : "Patient";
    for (String s : Files.readAllLines(Paths.get(a[0]))) {
      if (s.isBlank()) continue;
      StringBuilder b = new StringBuilder(s + " => ");
      try {
        TypeDetails t = e.check(null, type, type, type, e.parse(s));
        b.append(t.getCollectionStatus()).append(" ").append(t.describe());
      } catch (Throwable t) { b.append("ERR: ").append(String.valueOf(t.getMessage()).replace("\n"," ")); }
      System.out.println(b); System.out.flush();
    }
  }
}
