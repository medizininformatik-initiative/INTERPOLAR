// UNO adapter for LibreOffice. R supplies only cell addresses, types and values.
import com.sun.star.beans.PropertyValue;
import com.sun.star.bridge.XUnoUrlResolver;
import com.sun.star.comp.helper.Bootstrap;
import com.sun.star.frame.XComponentLoader;
import com.sun.star.frame.XDesktop;
import com.sun.star.frame.XStorable;
import com.sun.star.sheet.XSpreadsheet;
import com.sun.star.sheet.XSpreadsheetDocument;
import com.sun.star.table.XCell;
import com.sun.star.text.XText;
import com.sun.star.uno.UnoRuntime;
import com.sun.star.uno.XComponentContext;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

class FillCohort {
    static PropertyValue option(String name, Object value) {
        PropertyValue property = new PropertyValue();
        property.Name = name;
        property.Value = value;
        return property;
    }

    static XComponentContext connect(String pipe, Process office) throws Exception {
        XComponentContext local = Bootstrap.createInitialComponentContext(null);
        Object service = local.getServiceManager().createInstanceWithContext(
            "com.sun.star.bridge.UnoUrlResolver", local);
        XUnoUrlResolver resolver = UnoRuntime.queryInterface(XUnoUrlResolver.class, service);
        for (int attempt = 0; attempt < 150 && office.isAlive(); attempt++) {
            try {
                Object remote = resolver.resolve("uno:" + pipe + ";urp;StarOffice.ComponentContext");
                return UnoRuntime.queryInterface(XComponentContext.class, remote);
            } catch (com.sun.star.connection.NoConnectException ex) {
                Thread.sleep(100);
            }
        }
        throw new IllegalStateException("LibreOffice did not start");
    }

    static void fill(Path directory, XComponentContext context) throws Exception {
        Object desktop = context.getServiceManager().createInstanceWithContext(
            "com.sun.star.frame.Desktop", context);
        try {
            XComponentLoader loader = UnoRuntime.queryInterface(XComponentLoader.class, desktop);
            PropertyValue[] options = {option("Hidden", true), option("MacroExecutionMode", (short) 0),
                                       option("UpdateDocMode", (short) 0)};
            var book = loader.loadComponentFromURL(directory.resolve("result.xlsx").toUri().toString(),
                                                   "_blank", 0, options);
            XSpreadsheetDocument document = UnoRuntime.queryInterface(XSpreadsheetDocument.class, book);
            Object target = document.getSheets().getByName("INTERPOLARweite Population (MA)");
            XSpreadsheet sheet = UnoRuntime.queryInterface(XSpreadsheet.class, target);
            for (String line : Files.readAllLines(directory.resolve("values.tsv"))) {
                String[] parts = line.split("\\t", 3);
                XCell cell = sheet.getCellRangeByName(parts[0]).getCellByPosition(0, 0);
                if (parts[1].equals("number")) cell.setValue(Double.parseDouble(parts[2]));
                else UnoRuntime.queryInterface(XText.class, cell).setString(parts[2]);
            }
            UnoRuntime.queryInterface(XStorable.class, book).store();
            book.dispose();
        } finally {
            UnoRuntime.queryInterface(XDesktop.class, desktop).terminate();
        }
    }

    public static void main(String[] args) throws Exception {
        Path directory = Path.of(args[1]);
        String pipe = "pipe,name=cohort" + UUID.randomUUID().toString().replace("-", "");
        Process office = new ProcessBuilder(args[0], "-env:UserInstallation=" + directory.resolve("profile").toUri(),
            "--headless", "--norestore", "--nologo", "--accept=" + pipe + ";urp;").inheritIO().start();
        try {
            fill(directory, connect(pipe, office));
        } finally {
            office.destroy();
            if (!office.waitFor(5, TimeUnit.SECONDS)) office.destroyForcibly();
        }
    }
}
