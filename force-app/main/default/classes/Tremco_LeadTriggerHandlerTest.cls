@IsTest
private class Tremco_LeadTriggerHandlerTest {

    private static final String OPEN_STATUS = [SELECT ApiName FROM LeadStatus WHERE IsConverted = false LIMIT 1].ApiName;

    private static Lead buildLead(Integer index) {
        return new Lead(
            FirstName = 'Test',
            LastName = 'SSN329 Lead ' + index,
            Company = 'SSN329 Company ' + index,
            Email = 'ssn329.lead' + index + '@example.com',
            Status = OPEN_STATUS
        );
    }

    private static void convertLeads(List<Lead> leads) {
        List<LeadStatus> qualified = [SELECT ApiName FROM LeadStatus WHERE IsConverted = true AND ApiName = 'Qualified' LIMIT 1];
        String convertedStatus = qualified.isEmpty()
            ? [SELECT ApiName FROM LeadStatus WHERE IsConverted = true LIMIT 1].ApiName
            : qualified[0].ApiName;

        List<Database.LeadConvert> batch = new List<Database.LeadConvert>();
        for (Lead leadRecord : leads) {
            Database.LeadConvert converter = new Database.LeadConvert();
            converter.setLeadId(leadRecord.Id);
            converter.setConvertedStatus(convertedStatus);
            converter.setDoNotCreateOpportunity(true);
            batch.add(converter);
            // Database.convertLead accepts at most 100 records per call.
            if (batch.size() == 100) {
                assertConverted(Database.convertLead(batch));
                batch.clear();
            }
        }
        if (!batch.isEmpty()) {
            assertConverted(Database.convertLead(batch));
        }
    }

    private static void assertConverted(List<Database.LeadConvertResult> results) {
        for (Database.LeadConvertResult result : results) {
            System.assert(result.isSuccess(), 'Lead conversion failed: ' + result.getErrors());
        }
    }

    @IsTest
    static void convertingWithoutProjectCreatesMappedProject() {
        Lead leadRecord = buildLead(1);
        leadRecord.Project_Name__c = 'SSN329 New Tower';
        leadRecord.Project_Address__c = '100 Main St\nSuite 5';
        leadRecord.Project_City__c = 'A Very Long Project City Name';
        leadRecord.Project_Province_State__c = 'OH';
        leadRecord.Project_Postal_Zip_Code__c = '44101';
        leadRecord.Project_Country__c = 'United States';
        leadRecord.UTM_Campaign__c = 'campaign-new';
        leadRecord.UTM_Content__c = 'content-new';
        leadRecord.UTM_Source__c = 'source-new';
        leadRecord.UTM_Medium__c = 'medium-new';
        leadRecord.UTM_Term__c = 'term-new';
        insert leadRecord;

        Test.startTest();
        convertLeads(new List<Lead>{ leadRecord });
        Test.stopTest();

        Lead convertedLead = [SELECT ConvertedAccountId, OwnerId FROM Lead WHERE Id = :leadRecord.Id];
        List<Tremco_Project__c> projects = [
            SELECT Account_Assigned__c, OwnerId, Project_Street__c, Project_City__c,
                Project_State_Province__c, Project_Zip_Postal_Code__c, Project_Country__c,
                UTM_Campaign__c, UTM_Content__c, UTM_Source__c, UTM_Medium__c, UTM_Term__c
            FROM Tremco_Project__c
            WHERE Name = 'SSN329 New Tower'
        ];
        System.assertEquals(1, projects.size(), 'One project should be created for the converted lead.');
        Tremco_Project__c project = projects[0];
        System.assertEquals(convertedLead.ConvertedAccountId, project.Account_Assigned__c, 'Project should reference the converted account.');
        System.assertEquals(convertedLead.OwnerId, project.OwnerId, 'Project owner should match the lead owner.');
        System.assertEquals('100 Main St, Suite 5', project.Project_Street__c, 'Address line breaks should be flattened.');
        System.assertEquals('A Very Long Project City', project.Project_City__c, 'City should be fitted to the project field length.');
        System.assertEquals('OH', project.Project_State_Province__c, 'State should be mapped.');
        System.assertEquals('44101', project.Project_Zip_Postal_Code__c, 'Postal code should be mapped.');
        System.assertEquals('United States', project.Project_Country__c, 'Country should be mapped.');
        System.assertEquals('campaign-new', project.UTM_Campaign__c, 'UTM Campaign should be mapped.');
        System.assertEquals('content-new', project.UTM_Content__c, 'UTM Content should be mapped.');
        System.assertEquals('source-new', project.UTM_Source__c, 'UTM Source should be mapped.');
        System.assertEquals('medium-new', project.UTM_Medium__c, 'UTM Medium should be mapped.');
        System.assertEquals('term-new', project.UTM_Term__c, 'UTM Term should be mapped.');
    }

    @IsTest
    static void convertingWithExistingProjectFillsOnlyBlankFields() {
        Tremco_Project__c existingProject = new Tremco_Project__c(Name = 'SSN329 Existing Project', Project_City__c = 'Original City');
        insert existingProject;

        Lead leadRecord = buildLead(2);
        leadRecord.Tremco_Project__c = existingProject.Id;
        leadRecord.Project_Name__c = 'SSN329 Should Not Be Created';
        leadRecord.Project_Address__c = 'Lead Street';
        leadRecord.Project_City__c = 'Lead City';
        leadRecord.Project_Country__c = 'Canada';
        leadRecord.UTM_Campaign__c = 'campaign-existing';
        leadRecord.UTM_Content__c = 'content-existing';
        leadRecord.UTM_Source__c = 'source-existing';
        leadRecord.UTM_Medium__c = 'medium-existing';
        leadRecord.UTM_Term__c = 'term-existing';
        insert leadRecord;

        Test.startTest();
        convertLeads(new List<Lead>{ leadRecord });
        Test.stopTest();

        Lead convertedLead = [SELECT ConvertedAccountId FROM Lead WHERE Id = :leadRecord.Id];
        Tremco_Project__c project = [
            SELECT Account_Assigned__c, Project_Street__c, Project_City__c, Project_Country__c,
                UTM_Campaign__c, UTM_Content__c, UTM_Source__c, UTM_Medium__c, UTM_Term__c
            FROM Tremco_Project__c
            WHERE Id = :existingProject.Id
        ];
        System.assertEquals('Original City', project.Project_City__c, 'Populated project fields must not be overwritten.');
        System.assertEquals('Lead Street', project.Project_Street__c, 'Blank project fields should be filled from the lead.');
        System.assertEquals('Canada', project.Project_Country__c, 'Blank project fields should be filled from the lead.');
        System.assertEquals('campaign-existing', project.UTM_Campaign__c, 'Blank UTM fields should be filled from the lead.');
        System.assertEquals('content-existing', project.UTM_Content__c, 'Blank UTM fields should be filled from the lead.');
        System.assertEquals('source-existing', project.UTM_Source__c, 'Blank UTM fields should be filled from the lead.');
        System.assertEquals('medium-existing', project.UTM_Medium__c, 'Blank UTM fields should be filled from the lead.');
        System.assertEquals('term-existing', project.UTM_Term__c, 'Blank UTM fields should be filled from the lead.');
        System.assertEquals(convertedLead.ConvertedAccountId, project.Account_Assigned__c, 'Blank account should be filled with the converted account.');
        System.assertEquals(0, [SELECT COUNT() FROM Tremco_Project__c WHERE Name = 'SSN329 Should Not Be Created'],
            'No new project should be created when an existing project is selected.');
    }

    @IsTest
    static void icfLeadsAreLeftToTheIcfFlow() {
        Lead leadRecord = buildLead(3);
        leadRecord.Product_Type__c = Tremco_LeadTriggerHandler.ICF_PRODUCT_TYPE;
        leadRecord.Project_Name__c = 'SSN329 ICF Project';
        insert leadRecord;

        Test.startTest();
        convertLeads(new List<Lead>{ leadRecord });
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Tremco_Project__c WHERE Name = 'SSN329 ICF Project'],
            'ICF leads should not get a second project from the trigger.');
    }

    @IsTest
    static void updatesWithoutConversionDoNotCreateProjects() {
        Lead leadRecord = buildLead(4);
        leadRecord.Project_Name__c = 'SSN329 Unconverted Project';
        insert leadRecord;

        Test.startTest();
        leadRecord.Project_City__c = 'Columbus';
        update leadRecord;
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Tremco_Project__c WHERE Name = 'SSN329 Unconverted Project'],
            'Only conversions should create projects.');
    }

    @IsTest
    static void bulkConversionCreatesOneProjectPerLead() {
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 200; i++) {
            Lead leadRecord = buildLead(100 + i);
            leadRecord.Project_Name__c = 'SSN329 Bulk Project ' + i;
            leads.add(leadRecord);
        }
        insert leads;

        Test.startTest();
        convertLeads(leads);
        Test.stopTest();

        System.assertEquals(200, [SELECT COUNT() FROM Tremco_Project__c WHERE Name LIKE 'SSN329 Bulk Project %'],
            'Each converted lead should get its own project.');
    }

    @IsTest
    static void missingProjectNameFallsBackToCompany() {
        Lead leadRecord = buildLead(5);
        leadRecord.Project_Address__c = '  \n  ';
        insert leadRecord;

        Test.startTest();
        convertLeads(new List<Lead>{ leadRecord });
        Test.stopTest();

        List<Tremco_Project__c> projects = [SELECT Project_Street__c FROM Tremco_Project__c WHERE Name = 'SSN329 Company 5 Project'];
        System.assertEquals(1, projects.size(), 'Project name should fall back to the lead company.');
        System.assertEquals(null, projects[0].Project_Street__c, 'Whitespace-only lead values should not be copied.');
    }

    @IsTest
    static void completeExistingProjectIsLeftUnchanged() {
        Account assignedAccount = new Account(Name = 'SSN329 Assigned Account');
        insert assignedAccount;
        Tremco_Project__c existingProject = new Tremco_Project__c(
            Name = 'SSN329 Complete Project',
            Account_Assigned__c = assignedAccount.Id,
            Project_Street__c = 'Project Street',
            Project_City__c = 'Project City',
            Project_State_Province__c = 'ON',
            Project_Zip_Postal_Code__c = 'M5V 1A1',
            Project_Country__c = 'Canada'
        );
        insert existingProject;

        Lead leadRecord = buildLead(6);
        leadRecord.Tremco_Project__c = existingProject.Id;
        leadRecord.Project_Address__c = 'Lead Street';
        leadRecord.Project_City__c = 'Lead City';
        insert leadRecord;

        Test.startTest();
        convertLeads(new List<Lead>{ leadRecord });
        Test.stopTest();

        Tremco_Project__c project = [
            SELECT Account_Assigned__c, Project_Street__c, Project_City__c
            FROM Tremco_Project__c
            WHERE Id = :existingProject.Id
        ];
        System.assertEquals(assignedAccount.Id, project.Account_Assigned__c, 'Existing account must not be replaced.');
        System.assertEquals('Project Street', project.Project_Street__c, 'Existing street must not be replaced.');
        System.assertEquals('Project City', project.Project_City__c, 'Existing city must not be replaced.');
    }

    @IsTest
    static void failedProjectSaveAddsErrorToLead() {
        List<Database.SaveResult> failedResults = Database.insert(
            new List<Tremco_Project__c>{ new Tremco_Project__c(Name = 'x'.repeat(81)) }, false);
        Lead leadRecord = buildLead(7);

        Test.startTest();
        Tremco_LeadTriggerHandler.reportFailures(failedResults, new List<List<Lead>>{ new List<Lead>{ leadRecord } }, 'Prefix: ');
        Test.stopTest();

        System.assert(!failedResults[0].isSuccess(), 'Project without a name should fail to save.');
        System.assertEquals(1, leadRecord.getErrors().size(), 'The lead should carry the project save error.');
        System.assert(leadRecord.getErrors()[0].getMessage().startsWith('Prefix: '), 'Error should use the provided prefix.');
    }
}