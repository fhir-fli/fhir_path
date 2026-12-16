import 'dart:convert';
import 'dart:io';

import 'package:fhir_r4/fhir_r4.dart';
import 'package:fhir_r4_path/fhir_r4_path.dart';
import 'package:test/test.dart';

/// check(): the type of an expression's result, without running it.
///
/// Every expected value is the output of HL7's Java engine
/// (org.hl7.fhir.core 7.0.10, FHIRPathEngine.check with Patient as the
/// resource and context type), given the R4B 4.3.0 definitions the way the
/// validator loads them (R4BToR5Loader). Java's allowPolymorphicNames is
/// false, so these run with the same setting.
///
/// Errors are matched by message key and arguments: this engine prints the
/// key, not Java's English sentence.
///
/// test/fixtures/check_types_r4b holds every R4B base type, trimmed to what
/// type checking reads (tool/check_types/fixture.py). The cases come from
/// tool/check_types/Ck4.java over tool/check_types/corpus.txt, written in by
/// tool/check_types/gen_cases.py.
const _cases = <(String, String?, String, List<String>)>[
  (
    'name',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'active',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/boolean]',
    <String>[]
  ),
  (
    'id',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/id]',
    <String>[]
  ),
  (
    'name.family',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'name.given',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'name.given.first()',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'name.first()',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    "name.where(use = 'official')",
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.select(family)',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'Patient.name',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'Patient.name.family',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'Resource.id',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/id]',
    <String>[]
  ),
  (
    'DomainResource.text',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/Narrative]',
    <String>[]
  ),
  (
    'Patient.id',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/id]',
    <String>[]
  ),
  (
    'birthDate',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/date]',
    <String>[]
  ),
  (
    'birthDate + 1 year',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/date]',
    <String>[]
  ),
  (
    'deceased',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/boolean, http://hl7.org/fhir/StructureDefinition/dateTime]',
    <String>[]
  ),
  (
    'deceasedBoolean',
    null,
    'FHIRPATH_UNKNOWN_NAME',
    [
      'deceasedBoolean',
      '[http://hl7.org/fhir/StructureDefinition/Patient]',
    ]
  ),
  (
    'deceased.ofType(boolean)',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/boolean]',
    <String>[]
  ),
  (
    '(deceased as dateTime)',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/dateTime]',
    <String>[]
  ),
  (
    'deceased is boolean',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'multipleBirth',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/boolean, http://hl7.org/fhir/StructureDefinition/integer]',
    <String>[]
  ),
  (
    'gender',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/code]',
    <String>[]
  ),
  (
    'maritalStatus.coding.code',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/code]',
    <String>[]
  ),
  (
    'contact.name',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'contact.telecom.value',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'contact.relationship.coding',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Coding]',
    <String>[]
  ),
  (
    'link.other',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Reference]',
    <String>[]
  ),
  (
    'link.other.reference',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'generalPractitioner.reference',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'managingOrganization',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/Reference]',
    <String>[]
  ),
  (
    'managingOrganization.resolve()',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/Resource]',
    <String>[]
  ),
  (
    'extension',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Extension]',
    <String>[]
  ),
  (
    'extension.url',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/uri]',
    <String>[]
  ),
  (
    "extension('http://x').value",
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Address, http://hl7.org/fhir/StructureDefinition/Age, http://hl7.org/fhir/StructureDefinition/Annotation, http://hl7.org/fhir/StructureDefinition/Attachment, http://hl7.org/fhir/StructureDefinition/CodeableConcept, http://hl7.org/fhir/StructureDefinition/CodeableReference, http://hl7.org/fhir/StructureDefinition/Coding, http://hl7.org/fhir/StructureDefinition/ContactDetail, http://hl7.org/fhir/StructureDefinition/ContactPoint, http://hl7.org/fhir/StructureDefinition/Contributor, http://hl7.org/fhir/StructureDefinition/Count, http://hl7.org/fhir/StructureDefinition/DataRequirement, http://hl7.org/fhir/StructureDefinition/Distance, http://hl7.org/fhir/StructureDefinition/Dosage, http://hl7.org/fhir/StructureDefinition/Duration, http://hl7.org/fhir/StructureDefinition/Expression, http://hl7.org/fhir/StructureDefinition/HumanName, http://hl7.org/fhir/StructureDefinition/Identifier, http://hl7.org/fhir/StructureDefinition/Money, http://hl7.org/fhir/StructureDefinition/ParameterDefinition, http://hl7.org/fhir/StructureDefinition/Period, http://hl7.org/fhir/StructureDefinition/Quantity, http://hl7.org/fhir/StructureDefinition/Range, http://hl7.org/fhir/StructureDefinition/Ratio, http://hl7.org/fhir/StructureDefinition/RatioRange, http://hl7.org/fhir/StructureDefinition/Reference, http://hl7.org/fhir/StructureDefinition/RelatedArtifact, http://hl7.org/fhir/StructureDefinition/SampledData, http://hl7.org/fhir/StructureDefinition/Signature, http://hl7.org/fhir/StructureDefinition/Timing, http://hl7.org/fhir/StructureDefinition/TriggerDefinition, http://hl7.org/fhir/StructureDefinition/UsageContext, http://hl7.org/fhir/StructureDefinition/base64Binary, http://hl7.org/fhir/StructureDefinition/boolean, http://hl7.org/fhir/StructureDefinition/canonical, http://hl7.org/fhir/StructureDefinition/code, http://hl7.org/fhir/StructureDefinition/date, http://hl7.org/fhir/StructureDefinition/dateTime, http://hl7.org/fhir/StructureDefinition/decimal, http://hl7.org/fhir/StructureDefinition/id, http://hl7.org/fhir/StructureDefinition/instant, http://hl7.org/fhir/StructureDefinition/integer, http://hl7.org/fhir/StructureDefinition/markdown, http://hl7.org/fhir/StructureDefinition/oid, http://hl7.org/fhir/StructureDefinition/positiveInt, http://hl7.org/fhir/StructureDefinition/string, http://hl7.org/fhir/StructureDefinition/time, http://hl7.org/fhir/StructureDefinition/unsignedInt, http://hl7.org/fhir/StructureDefinition/uri, http://hl7.org/fhir/StructureDefinition/url, http://hl7.org/fhir/StructureDefinition/uuid]',
    <String>[]
  ),
  (
    'text.div',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/xhtml]',
    <String>[]
  ),
  (
    'text.status',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/code]',
    <String>[]
  ),
  (
    'meta.profile',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/canonical]',
    <String>[]
  ),
  (
    'meta.lastUpdated',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/instant]',
    <String>[]
  ),
  (
    "identifier.where(system = 'x').value",
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'identifier.period.start',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/dateTime]',
    <String>[]
  ),
  (
    'photo.data',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/base64Binary]',
    <String>[]
  ),
  (
    'communication.language.coding.display',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'address.line',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'address.line.count()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    'telecom.exists()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.exists() and active',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.count() > 1',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'iif(active, name, telecom)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/ContactPoint, http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'coalesce(name.family, name.text)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    "coalesce(name, 'x')",
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName, http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.coalesce(family)',
    null,
    'FHIRPATH_UNKNOWN_NAME',
    [
      'family',
      '[http://hl7.org/fhir/StructureDefinition/Patient]',
    ]
  ),
  (
    'name.children()',
    'UNORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Extension, http://hl7.org/fhir/StructureDefinition/Period, http://hl7.org/fhir/StructureDefinition/code, http://hl7.org/fhir/StructureDefinition/string, http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'foo',
    null,
    'FHIRPATH_UNKNOWN_NAME',
    [
      'foo',
      '[http://hl7.org/fhir/StructureDefinition/Patient]',
    ]
  ),
  (
    'name.foo',
    null,
    'FHIRPATH_UNKNOWN_NAME',
    [
      'foo',
      '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    ]
  ),
  (
    'contained',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/Account, http://hl7.org/fhir/StructureDefinition/ActivityDefinition, http://hl7.org/fhir/StructureDefinition/AdministrableProductDefinition, http://hl7.org/fhir/StructureDefinition/AdverseEvent, http://hl7.org/fhir/StructureDefinition/AllergyIntolerance, http://hl7.org/fhir/StructureDefinition/Appointment, http://hl7.org/fhir/StructureDefinition/AppointmentResponse, http://hl7.org/fhir/StructureDefinition/AuditEvent, http://hl7.org/fhir/StructureDefinition/Basic, http://hl7.org/fhir/StructureDefinition/Binary, http://hl7.org/fhir/StructureDefinition/BiologicallyDerivedProduct, http://hl7.org/fhir/StructureDefinition/BodyStructure, http://hl7.org/fhir/StructureDefinition/Bundle, http://hl7.org/fhir/StructureDefinition/CapabilityStatement, http://hl7.org/fhir/StructureDefinition/CarePlan, http://hl7.org/fhir/StructureDefinition/CareTeam, http://hl7.org/fhir/StructureDefinition/CatalogEntry, http://hl7.org/fhir/StructureDefinition/ChargeItem, http://hl7.org/fhir/StructureDefinition/ChargeItemDefinition, http://hl7.org/fhir/StructureDefinition/Citation, http://hl7.org/fhir/StructureDefinition/Claim, http://hl7.org/fhir/StructureDefinition/ClaimResponse, http://hl7.org/fhir/StructureDefinition/ClinicalImpression, http://hl7.org/fhir/StructureDefinition/ClinicalUseDefinition, http://hl7.org/fhir/StructureDefinition/CodeSystem, http://hl7.org/fhir/StructureDefinition/Communication, http://hl7.org/fhir/StructureDefinition/CommunicationRequest, http://hl7.org/fhir/StructureDefinition/CompartmentDefinition, http://hl7.org/fhir/StructureDefinition/Composition, http://hl7.org/fhir/StructureDefinition/ConceptMap, http://hl7.org/fhir/StructureDefinition/Condition, http://hl7.org/fhir/StructureDefinition/Consent, http://hl7.org/fhir/StructureDefinition/Contract, http://hl7.org/fhir/StructureDefinition/Coverage, http://hl7.org/fhir/StructureDefinition/CoverageEligibilityRequest, http://hl7.org/fhir/StructureDefinition/CoverageEligibilityResponse, http://hl7.org/fhir/StructureDefinition/DetectedIssue, http://hl7.org/fhir/StructureDefinition/Device, http://hl7.org/fhir/StructureDefinition/DeviceDefinition, http://hl7.org/fhir/StructureDefinition/DeviceMetric, http://hl7.org/fhir/StructureDefinition/DeviceRequest, http://hl7.org/fhir/StructureDefinition/DeviceUseStatement, http://hl7.org/fhir/StructureDefinition/DiagnosticReport, http://hl7.org/fhir/StructureDefinition/DocumentManifest, http://hl7.org/fhir/StructureDefinition/DocumentReference, http://hl7.org/fhir/StructureDefinition/DomainResource, http://hl7.org/fhir/StructureDefinition/Encounter, http://hl7.org/fhir/StructureDefinition/Endpoint, http://hl7.org/fhir/StructureDefinition/EnrollmentRequest, http://hl7.org/fhir/StructureDefinition/EnrollmentResponse, http://hl7.org/fhir/StructureDefinition/EpisodeOfCare, http://hl7.org/fhir/StructureDefinition/EventDefinition, http://hl7.org/fhir/StructureDefinition/Evidence, http://hl7.org/fhir/StructureDefinition/EvidenceReport, http://hl7.org/fhir/StructureDefinition/EvidenceVariable, http://hl7.org/fhir/StructureDefinition/ExampleScenario, http://hl7.org/fhir/StructureDefinition/ExplanationOfBenefit, http://hl7.org/fhir/StructureDefinition/FamilyMemberHistory, http://hl7.org/fhir/StructureDefinition/Flag, http://hl7.org/fhir/StructureDefinition/Goal, http://hl7.org/fhir/StructureDefinition/GraphDefinition, http://hl7.org/fhir/StructureDefinition/Group, http://hl7.org/fhir/StructureDefinition/GuidanceResponse, http://hl7.org/fhir/StructureDefinition/HealthcareService, http://hl7.org/fhir/StructureDefinition/ImagingStudy, http://hl7.org/fhir/StructureDefinition/Immunization, http://hl7.org/fhir/StructureDefinition/ImmunizationEvaluation, http://hl7.org/fhir/StructureDefinition/ImmunizationRecommendation, http://hl7.org/fhir/StructureDefinition/ImplementationGuide, http://hl7.org/fhir/StructureDefinition/Ingredient, http://hl7.org/fhir/StructureDefinition/InsurancePlan, http://hl7.org/fhir/StructureDefinition/Invoice, http://hl7.org/fhir/StructureDefinition/Library, http://hl7.org/fhir/StructureDefinition/Linkage, http://hl7.org/fhir/StructureDefinition/List, http://hl7.org/fhir/StructureDefinition/Location, http://hl7.org/fhir/StructureDefinition/ManufacturedItemDefinition, http://hl7.org/fhir/StructureDefinition/Measure, http://hl7.org/fhir/StructureDefinition/MeasureReport, http://hl7.org/fhir/StructureDefinition/Media, http://hl7.org/fhir/StructureDefinition/Medication, http://hl7.org/fhir/StructureDefinition/MedicationAdministration, http://hl7.org/fhir/StructureDefinition/MedicationDispense, http://hl7.org/fhir/StructureDefinition/MedicationKnowledge, http://hl7.org/fhir/StructureDefinition/MedicationRequest, http://hl7.org/fhir/StructureDefinition/MedicationStatement, http://hl7.org/fhir/StructureDefinition/MedicinalProductDefinition, http://hl7.org/fhir/StructureDefinition/MessageDefinition, http://hl7.org/fhir/StructureDefinition/MessageHeader, http://hl7.org/fhir/StructureDefinition/MolecularSequence, http://hl7.org/fhir/StructureDefinition/NamingSystem, http://hl7.org/fhir/StructureDefinition/NutritionOrder, http://hl7.org/fhir/StructureDefinition/NutritionProduct, http://hl7.org/fhir/StructureDefinition/Observation, http://hl7.org/fhir/StructureDefinition/ObservationDefinition, http://hl7.org/fhir/StructureDefinition/OperationDefinition, http://hl7.org/fhir/StructureDefinition/OperationOutcome, http://hl7.org/fhir/StructureDefinition/Organization, http://hl7.org/fhir/StructureDefinition/OrganizationAffiliation, http://hl7.org/fhir/StructureDefinition/PackagedProductDefinition, http://hl7.org/fhir/StructureDefinition/Parameters, http://hl7.org/fhir/StructureDefinition/Patient, http://hl7.org/fhir/StructureDefinition/PaymentNotice, http://hl7.org/fhir/StructureDefinition/PaymentReconciliation, http://hl7.org/fhir/StructureDefinition/Person, http://hl7.org/fhir/StructureDefinition/PlanDefinition, http://hl7.org/fhir/StructureDefinition/Practitioner, http://hl7.org/fhir/StructureDefinition/PractitionerRole, http://hl7.org/fhir/StructureDefinition/Procedure, http://hl7.org/fhir/StructureDefinition/Provenance, http://hl7.org/fhir/StructureDefinition/Questionnaire, http://hl7.org/fhir/StructureDefinition/QuestionnaireResponse, http://hl7.org/fhir/StructureDefinition/RegulatedAuthorization, http://hl7.org/fhir/StructureDefinition/RelatedPerson, http://hl7.org/fhir/StructureDefinition/RequestGroup, http://hl7.org/fhir/StructureDefinition/ResearchDefinition, http://hl7.org/fhir/StructureDefinition/ResearchElementDefinition, http://hl7.org/fhir/StructureDefinition/ResearchStudy, http://hl7.org/fhir/StructureDefinition/ResearchSubject, http://hl7.org/fhir/StructureDefinition/RiskAssessment, http://hl7.org/fhir/StructureDefinition/Schedule, http://hl7.org/fhir/StructureDefinition/SearchParameter, http://hl7.org/fhir/StructureDefinition/ServiceRequest, http://hl7.org/fhir/StructureDefinition/Slot, http://hl7.org/fhir/StructureDefinition/Specimen, http://hl7.org/fhir/StructureDefinition/SpecimenDefinition, http://hl7.org/fhir/StructureDefinition/StructureDefinition, http://hl7.org/fhir/StructureDefinition/StructureMap, http://hl7.org/fhir/StructureDefinition/Subscription, http://hl7.org/fhir/StructureDefinition/SubscriptionStatus, http://hl7.org/fhir/StructureDefinition/SubscriptionTopic, http://hl7.org/fhir/StructureDefinition/Substance, http://hl7.org/fhir/StructureDefinition/SubstanceDefinition, http://hl7.org/fhir/StructureDefinition/SupplyDelivery, http://hl7.org/fhir/StructureDefinition/SupplyRequest, http://hl7.org/fhir/StructureDefinition/Task, http://hl7.org/fhir/StructureDefinition/TerminologyCapabilities, http://hl7.org/fhir/StructureDefinition/TestReport, http://hl7.org/fhir/StructureDefinition/TestScript, http://hl7.org/fhir/StructureDefinition/ValueSet, http://hl7.org/fhir/StructureDefinition/VerificationResult, http://hl7.org/fhir/StructureDefinition/VisionPrescription]',
    <String>[]
  ),
  (
    r'$this',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/Patient]',
    <String>[]
  ),
  (
    r'$this.name',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    '%resource.name',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    '1 + 1',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    "'a' + name.family",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.family.length()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    "name.given.join(', ')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.distinct()',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.repeat(family)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'name.family | name.given',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'name.family.combine(name.given)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'active.not()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'today()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.DateTime]',
    <String>[]
  ),
  (
    'birthDate < today()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'deceased.select($this is boolean implies $this)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'deceased.select(iif($this is boolean, $this, $this.toString()))',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/boolean, http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    r'deceased.select($this is dateTime and $this > @2020-01-01)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'deceased.select($this is boolean or $this > @2020-01-01)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'deceased.select(($this is boolean).not() or $this)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'deceased.select($this.is(boolean) and $this)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'deceased.select(is(boolean) and $this)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'deceased.select($this is dateTime and $this.lowBoundary().exists())',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'multipleBirth.select($this is integer and $this > 1)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    r'contained.select(iif($this is Patient, name, {}))',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'active + 1',
    null,
    'FHIRPATH_OP_INCOMPATIBLE',
    [
      '+',
      '[http://hl7.org/fhir/StructureDefinition/boolean]',
      '[http://hl7.org/fhirpath/System.Integer]',
    ]
  ),
  (
    'birthDate + birthDate',
    null,
    'FHIRPATH_ARITHMETIC_PLUS',
    [
      'http://hl7.org/fhir/StructureDefinition/date',
      'http://hl7.org/fhir/StructureDefinition/date',
    ]
  ),
  (
    'birthDate - 1 day',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/date]',
    <String>[]
  ),
  (
    'name.family & 1',
    null,
    'FHIRPATH_OP_INCOMPATIBLE',
    [
      '&',
      '[http://hl7.org/fhir/StructureDefinition/string]',
      '[http://hl7.org/fhirpath/System.Integer]',
    ]
  ),
  (
    '1 / 2',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    '5 div 2',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    '5 mod 2',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    '2.0 * 3',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    "5 'mg' * 2",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Quantity]',
    <String>[]
  ),
  (
    "5 'mg' / 2",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Quantity]',
    <String>[]
  ),
  ('-1', 'SINGLETON', '[http://hl7.org/fhirpath/System.Integer]', <String>[]),
  ('-1.5', 'SINGLETON', '[http://hl7.org/fhirpath/System.Decimal]', <String>[]),
  (
    'name.family.substring(1, 2)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.family.toChars()',
    'ORDERED',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    "name.given.split(',')",
    'ORDERED',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.tail()',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.skip(1)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.take(1)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.intersect(name)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.exclude(name)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.single()',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.last()',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.given.subsetOf(name.family)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.given.supersetOf(name.family)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.family.abs()',
    null,
    'FHIRPATH_NUMERICAL_ONLY',
    [
      'abs',
      '[http://hl7.org/fhir/StructureDefinition/string]',
    ]
  ),
  (
    '1.power(2)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    '1.5.power(2)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    '4.sqrt()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    '1.5.round()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    '1.5.round(1)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    '1.5.floor()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    '1.5.precision()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    'birthDate.lowBoundary()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.DateTime, http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    'birthDate.highBoundary(8)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.DateTime, http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    '1.5.lowBoundary()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    'active.round()',
    null,
    'FHIRPATH_DECIMAL_ONLY',
    [
      'round',
      '[http://hl7.org/fhir/StructureDefinition/boolean]',
    ]
  ),
  (
    "gender.trace('x')",
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/code]',
    <String>[]
  ),
  (
    'name.select(given | family)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    "defineVariable('v', name).select(%v)",
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'link.other.where(resolve() is Patient)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Reference]',
    <String>[]
  ),
  (
    'managingOrganization.resolve().name',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName, http://hl7.org/fhir/StructureDefinition/MedicinalProductDefinition#MedicinalProductDefinition.name, http://hl7.org/fhir/StructureDefinition/SubstanceDefinition#SubstanceDefinition.name, http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'generalPractitioner.resolve().ofType(Practitioner).name',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'extension.value.ofType(string)',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'extension.value',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Address, http://hl7.org/fhir/StructureDefinition/Age, http://hl7.org/fhir/StructureDefinition/Annotation, http://hl7.org/fhir/StructureDefinition/Attachment, http://hl7.org/fhir/StructureDefinition/CodeableConcept, http://hl7.org/fhir/StructureDefinition/CodeableReference, http://hl7.org/fhir/StructureDefinition/Coding, http://hl7.org/fhir/StructureDefinition/ContactDetail, http://hl7.org/fhir/StructureDefinition/ContactPoint, http://hl7.org/fhir/StructureDefinition/Contributor, http://hl7.org/fhir/StructureDefinition/Count, http://hl7.org/fhir/StructureDefinition/DataRequirement, http://hl7.org/fhir/StructureDefinition/Distance, http://hl7.org/fhir/StructureDefinition/Dosage, http://hl7.org/fhir/StructureDefinition/Duration, http://hl7.org/fhir/StructureDefinition/Expression, http://hl7.org/fhir/StructureDefinition/HumanName, http://hl7.org/fhir/StructureDefinition/Identifier, http://hl7.org/fhir/StructureDefinition/Money, http://hl7.org/fhir/StructureDefinition/ParameterDefinition, http://hl7.org/fhir/StructureDefinition/Period, http://hl7.org/fhir/StructureDefinition/Quantity, http://hl7.org/fhir/StructureDefinition/Range, http://hl7.org/fhir/StructureDefinition/Ratio, http://hl7.org/fhir/StructureDefinition/RatioRange, http://hl7.org/fhir/StructureDefinition/Reference, http://hl7.org/fhir/StructureDefinition/RelatedArtifact, http://hl7.org/fhir/StructureDefinition/SampledData, http://hl7.org/fhir/StructureDefinition/Signature, http://hl7.org/fhir/StructureDefinition/Timing, http://hl7.org/fhir/StructureDefinition/TriggerDefinition, http://hl7.org/fhir/StructureDefinition/UsageContext, http://hl7.org/fhir/StructureDefinition/base64Binary, http://hl7.org/fhir/StructureDefinition/boolean, http://hl7.org/fhir/StructureDefinition/canonical, http://hl7.org/fhir/StructureDefinition/code, http://hl7.org/fhir/StructureDefinition/date, http://hl7.org/fhir/StructureDefinition/dateTime, http://hl7.org/fhir/StructureDefinition/decimal, http://hl7.org/fhir/StructureDefinition/id, http://hl7.org/fhir/StructureDefinition/instant, http://hl7.org/fhir/StructureDefinition/integer, http://hl7.org/fhir/StructureDefinition/markdown, http://hl7.org/fhir/StructureDefinition/oid, http://hl7.org/fhir/StructureDefinition/positiveInt, http://hl7.org/fhir/StructureDefinition/string, http://hl7.org/fhir/StructureDefinition/time, http://hl7.org/fhir/StructureDefinition/unsignedInt, http://hl7.org/fhir/StructureDefinition/uri, http://hl7.org/fhir/StructureDefinition/url, http://hl7.org/fhir/StructureDefinition/uuid]',
    <String>[]
  ),
  (
    'name.type()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.ClassInfo]',
    <String>[]
  ),
  (
    '1.type()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.SimpleTypeInfo]',
    <String>[]
  ),
  (
    'active.type()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.ClassInfo]',
    <String>[]
  ),
  (
    r'name.aggregate($total)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Account, http://hl7.org/fhir/StructureDefinition/ActivityDefinition, http://hl7.org/fhir/StructureDefinition/Address, http://hl7.org/fhir/StructureDefinition/AdministrableProductDefinition, http://hl7.org/fhir/StructureDefinition/AdverseEvent, http://hl7.org/fhir/StructureDefinition/Age, http://hl7.org/fhir/StructureDefinition/AllergyIntolerance, http://hl7.org/fhir/StructureDefinition/Annotation, http://hl7.org/fhir/StructureDefinition/Appointment, http://hl7.org/fhir/StructureDefinition/AppointmentResponse, http://hl7.org/fhir/StructureDefinition/Attachment, http://hl7.org/fhir/StructureDefinition/AuditEvent, http://hl7.org/fhir/StructureDefinition/BackboneElement, http://hl7.org/fhir/StructureDefinition/Basic, http://hl7.org/fhir/StructureDefinition/Binary, http://hl7.org/fhir/StructureDefinition/BiologicallyDerivedProduct, http://hl7.org/fhir/StructureDefinition/BodyStructure, http://hl7.org/fhir/StructureDefinition/Bundle, http://hl7.org/fhir/StructureDefinition/CapabilityStatement, http://hl7.org/fhir/StructureDefinition/CarePlan, http://hl7.org/fhir/StructureDefinition/CareTeam, http://hl7.org/fhir/StructureDefinition/CatalogEntry, http://hl7.org/fhir/StructureDefinition/ChargeItem, http://hl7.org/fhir/StructureDefinition/ChargeItemDefinition, http://hl7.org/fhir/StructureDefinition/Citation, http://hl7.org/fhir/StructureDefinition/Claim, http://hl7.org/fhir/StructureDefinition/ClaimResponse, http://hl7.org/fhir/StructureDefinition/ClinicalImpression, http://hl7.org/fhir/StructureDefinition/ClinicalUseDefinition, http://hl7.org/fhir/StructureDefinition/CodeSystem, http://hl7.org/fhir/StructureDefinition/CodeableConcept, http://hl7.org/fhir/StructureDefinition/CodeableReference, http://hl7.org/fhir/StructureDefinition/Coding, http://hl7.org/fhir/StructureDefinition/Communication, http://hl7.org/fhir/StructureDefinition/CommunicationRequest, http://hl7.org/fhir/StructureDefinition/CompartmentDefinition, http://hl7.org/fhir/StructureDefinition/Composition, http://hl7.org/fhir/StructureDefinition/ConceptMap, http://hl7.org/fhir/StructureDefinition/Condition, http://hl7.org/fhir/StructureDefinition/Consent, http://hl7.org/fhir/StructureDefinition/ContactDetail, http://hl7.org/fhir/StructureDefinition/ContactPoint, http://hl7.org/fhir/StructureDefinition/Contract, http://hl7.org/fhir/StructureDefinition/Contributor, http://hl7.org/fhir/StructureDefinition/Count, http://hl7.org/fhir/StructureDefinition/Coverage, http://hl7.org/fhir/StructureDefinition/CoverageEligibilityRequest, http://hl7.org/fhir/StructureDefinition/CoverageEligibilityResponse, http://hl7.org/fhir/StructureDefinition/DataRequirement, http://hl7.org/fhir/StructureDefinition/DataType, http://hl7.org/fhir/StructureDefinition/DetectedIssue, http://hl7.org/fhir/StructureDefinition/Device, http://hl7.org/fhir/StructureDefinition/DeviceDefinition, http://hl7.org/fhir/StructureDefinition/DeviceMetric, http://hl7.org/fhir/StructureDefinition/DeviceRequest, http://hl7.org/fhir/StructureDefinition/DeviceUseStatement, http://hl7.org/fhir/StructureDefinition/DiagnosticReport, http://hl7.org/fhir/StructureDefinition/Distance, http://hl7.org/fhir/StructureDefinition/DocumentManifest, http://hl7.org/fhir/StructureDefinition/DocumentReference, http://hl7.org/fhir/StructureDefinition/DomainResource, http://hl7.org/fhir/StructureDefinition/Dosage, http://hl7.org/fhir/StructureDefinition/Duration, http://hl7.org/fhir/StructureDefinition/ElementDefinition, http://hl7.org/fhir/StructureDefinition/Encounter, http://hl7.org/fhir/StructureDefinition/Endpoint, http://hl7.org/fhir/StructureDefinition/EnrollmentRequest, http://hl7.org/fhir/StructureDefinition/EnrollmentResponse, http://hl7.org/fhir/StructureDefinition/EpisodeOfCare, http://hl7.org/fhir/StructureDefinition/EventDefinition, http://hl7.org/fhir/StructureDefinition/Evidence, http://hl7.org/fhir/StructureDefinition/EvidenceReport, http://hl7.org/fhir/StructureDefinition/EvidenceVariable, http://hl7.org/fhir/StructureDefinition/ExampleScenario, http://hl7.org/fhir/StructureDefinition/ExplanationOfBenefit, http://hl7.org/fhir/StructureDefinition/Expression, http://hl7.org/fhir/StructureDefinition/Extension, http://hl7.org/fhir/StructureDefinition/FamilyMemberHistory, http://hl7.org/fhir/StructureDefinition/Flag, http://hl7.org/fhir/StructureDefinition/Goal, http://hl7.org/fhir/StructureDefinition/GraphDefinition, http://hl7.org/fhir/StructureDefinition/Group, http://hl7.org/fhir/StructureDefinition/GuidanceResponse, http://hl7.org/fhir/StructureDefinition/HealthcareService, http://hl7.org/fhir/StructureDefinition/HumanName, http://hl7.org/fhir/StructureDefinition/Identifier, http://hl7.org/fhir/StructureDefinition/ImagingStudy, http://hl7.org/fhir/StructureDefinition/Immunization, http://hl7.org/fhir/StructureDefinition/ImmunizationEvaluation, http://hl7.org/fhir/StructureDefinition/ImmunizationRecommendation, http://hl7.org/fhir/StructureDefinition/ImplementationGuide, http://hl7.org/fhir/StructureDefinition/Ingredient, http://hl7.org/fhir/StructureDefinition/InsurancePlan, http://hl7.org/fhir/StructureDefinition/Invoice, http://hl7.org/fhir/StructureDefinition/Library, http://hl7.org/fhir/StructureDefinition/Linkage, http://hl7.org/fhir/StructureDefinition/List, http://hl7.org/fhir/StructureDefinition/Location, http://hl7.org/fhir/StructureDefinition/ManufacturedItemDefinition, http://hl7.org/fhir/StructureDefinition/MarketingStatus, http://hl7.org/fhir/StructureDefinition/Measure, http://hl7.org/fhir/StructureDefinition/MeasureReport, http://hl7.org/fhir/StructureDefinition/Media, http://hl7.org/fhir/StructureDefinition/Medication, http://hl7.org/fhir/StructureDefinition/MedicationAdministration, http://hl7.org/fhir/StructureDefinition/MedicationDispense, http://hl7.org/fhir/StructureDefinition/MedicationKnowledge, http://hl7.org/fhir/StructureDefinition/MedicationRequest, http://hl7.org/fhir/StructureDefinition/MedicationStatement, http://hl7.org/fhir/StructureDefinition/MedicinalProductDefinition, http://hl7.org/fhir/StructureDefinition/MessageDefinition, http://hl7.org/fhir/StructureDefinition/MessageHeader, http://hl7.org/fhir/StructureDefinition/Meta, http://hl7.org/fhir/StructureDefinition/MolecularSequence, http://hl7.org/fhir/StructureDefinition/Money, http://hl7.org/fhir/StructureDefinition/NamingSystem, http://hl7.org/fhir/StructureDefinition/Narrative, http://hl7.org/fhir/StructureDefinition/NutritionOrder, http://hl7.org/fhir/StructureDefinition/NutritionProduct, http://hl7.org/fhir/StructureDefinition/Observation, http://hl7.org/fhir/StructureDefinition/ObservationDefinition, http://hl7.org/fhir/StructureDefinition/OperationDefinition, http://hl7.org/fhir/StructureDefinition/OperationOutcome, http://hl7.org/fhir/StructureDefinition/Organization, http://hl7.org/fhir/StructureDefinition/OrganizationAffiliation, http://hl7.org/fhir/StructureDefinition/PackagedProductDefinition, http://hl7.org/fhir/StructureDefinition/ParameterDefinition, http://hl7.org/fhir/StructureDefinition/Parameters, http://hl7.org/fhir/StructureDefinition/Patient, http://hl7.org/fhir/StructureDefinition/PaymentNotice, http://hl7.org/fhir/StructureDefinition/PaymentReconciliation, http://hl7.org/fhir/StructureDefinition/Period, http://hl7.org/fhir/StructureDefinition/Person, http://hl7.org/fhir/StructureDefinition/PlanDefinition, http://hl7.org/fhir/StructureDefinition/Population, http://hl7.org/fhir/StructureDefinition/Practitioner, http://hl7.org/fhir/StructureDefinition/PractitionerRole, http://hl7.org/fhir/StructureDefinition/Procedure, http://hl7.org/fhir/StructureDefinition/ProdCharacteristic, http://hl7.org/fhir/StructureDefinition/ProductShelfLife, http://hl7.org/fhir/StructureDefinition/Provenance, http://hl7.org/fhir/StructureDefinition/Quantity, http://hl7.org/fhir/StructureDefinition/Questionnaire, http://hl7.org/fhir/StructureDefinition/QuestionnaireResponse, http://hl7.org/fhir/StructureDefinition/Range, http://hl7.org/fhir/StructureDefinition/Ratio, http://hl7.org/fhir/StructureDefinition/RatioRange, http://hl7.org/fhir/StructureDefinition/Reference, http://hl7.org/fhir/StructureDefinition/RegulatedAuthorization, http://hl7.org/fhir/StructureDefinition/RelatedArtifact, http://hl7.org/fhir/StructureDefinition/RelatedPerson, http://hl7.org/fhir/StructureDefinition/RequestGroup, http://hl7.org/fhir/StructureDefinition/ResearchDefinition, http://hl7.org/fhir/StructureDefinition/ResearchElementDefinition, http://hl7.org/fhir/StructureDefinition/ResearchStudy, http://hl7.org/fhir/StructureDefinition/ResearchSubject, http://hl7.org/fhir/StructureDefinition/RiskAssessment, http://hl7.org/fhir/StructureDefinition/SampledData, http://hl7.org/fhir/StructureDefinition/Schedule, http://hl7.org/fhir/StructureDefinition/SearchParameter, http://hl7.org/fhir/StructureDefinition/ServiceRequest, http://hl7.org/fhir/StructureDefinition/Signature, http://hl7.org/fhir/StructureDefinition/Slot, http://hl7.org/fhir/StructureDefinition/Specimen, http://hl7.org/fhir/StructureDefinition/SpecimenDefinition, http://hl7.org/fhir/StructureDefinition/StructureDefinition, http://hl7.org/fhir/StructureDefinition/StructureMap, http://hl7.org/fhir/StructureDefinition/Subscription, http://hl7.org/fhir/StructureDefinition/SubscriptionStatus, http://hl7.org/fhir/StructureDefinition/SubscriptionTopic, http://hl7.org/fhir/StructureDefinition/Substance, http://hl7.org/fhir/StructureDefinition/SubstanceDefinition, http://hl7.org/fhir/StructureDefinition/SupplyDelivery, http://hl7.org/fhir/StructureDefinition/SupplyRequest, http://hl7.org/fhir/StructureDefinition/Task, http://hl7.org/fhir/StructureDefinition/TerminologyCapabilities, http://hl7.org/fhir/StructureDefinition/TestReport, http://hl7.org/fhir/StructureDefinition/TestScript, http://hl7.org/fhir/StructureDefinition/Timing, http://hl7.org/fhir/StructureDefinition/TriggerDefinition, http://hl7.org/fhir/StructureDefinition/UsageContext, http://hl7.org/fhir/StructureDefinition/ValueSet, http://hl7.org/fhir/StructureDefinition/VerificationResult, http://hl7.org/fhir/StructureDefinition/VisionPrescription, http://hl7.org/fhir/StructureDefinition/base64Binary, http://hl7.org/fhir/StructureDefinition/boolean, http://hl7.org/fhir/StructureDefinition/canonical, http://hl7.org/fhir/StructureDefinition/code, http://hl7.org/fhir/StructureDefinition/date, http://hl7.org/fhir/StructureDefinition/dateTime, http://hl7.org/fhir/StructureDefinition/decimal, http://hl7.org/fhir/StructureDefinition/id, http://hl7.org/fhir/StructureDefinition/instant, http://hl7.org/fhir/StructureDefinition/integer, http://hl7.org/fhir/StructureDefinition/markdown, http://hl7.org/fhir/StructureDefinition/oid, http://hl7.org/fhir/StructureDefinition/positiveInt, http://hl7.org/fhir/StructureDefinition/string, http://hl7.org/fhir/StructureDefinition/time, http://hl7.org/fhir/StructureDefinition/unsignedInt, http://hl7.org/fhir/StructureDefinition/uri, http://hl7.org/fhir/StructureDefinition/url, http://hl7.org/fhir/StructureDefinition/uuid, http://hl7.org/fhir/StructureDefinition/xhtml]',
    <String>[]
  ),
  (
    r'name.aggregate($this, 0)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/Account, http://hl7.org/fhir/StructureDefinition/ActivityDefinition, http://hl7.org/fhir/StructureDefinition/Address, http://hl7.org/fhir/StructureDefinition/AdministrableProductDefinition, http://hl7.org/fhir/StructureDefinition/AdverseEvent, http://hl7.org/fhir/StructureDefinition/Age, http://hl7.org/fhir/StructureDefinition/AllergyIntolerance, http://hl7.org/fhir/StructureDefinition/Annotation, http://hl7.org/fhir/StructureDefinition/Appointment, http://hl7.org/fhir/StructureDefinition/AppointmentResponse, http://hl7.org/fhir/StructureDefinition/Attachment, http://hl7.org/fhir/StructureDefinition/AuditEvent, http://hl7.org/fhir/StructureDefinition/BackboneElement, http://hl7.org/fhir/StructureDefinition/Basic, http://hl7.org/fhir/StructureDefinition/Binary, http://hl7.org/fhir/StructureDefinition/BiologicallyDerivedProduct, http://hl7.org/fhir/StructureDefinition/BodyStructure, http://hl7.org/fhir/StructureDefinition/Bundle, http://hl7.org/fhir/StructureDefinition/CapabilityStatement, http://hl7.org/fhir/StructureDefinition/CarePlan, http://hl7.org/fhir/StructureDefinition/CareTeam, http://hl7.org/fhir/StructureDefinition/CatalogEntry, http://hl7.org/fhir/StructureDefinition/ChargeItem, http://hl7.org/fhir/StructureDefinition/ChargeItemDefinition, http://hl7.org/fhir/StructureDefinition/Citation, http://hl7.org/fhir/StructureDefinition/Claim, http://hl7.org/fhir/StructureDefinition/ClaimResponse, http://hl7.org/fhir/StructureDefinition/ClinicalImpression, http://hl7.org/fhir/StructureDefinition/ClinicalUseDefinition, http://hl7.org/fhir/StructureDefinition/CodeSystem, http://hl7.org/fhir/StructureDefinition/CodeableConcept, http://hl7.org/fhir/StructureDefinition/CodeableReference, http://hl7.org/fhir/StructureDefinition/Coding, http://hl7.org/fhir/StructureDefinition/Communication, http://hl7.org/fhir/StructureDefinition/CommunicationRequest, http://hl7.org/fhir/StructureDefinition/CompartmentDefinition, http://hl7.org/fhir/StructureDefinition/Composition, http://hl7.org/fhir/StructureDefinition/ConceptMap, http://hl7.org/fhir/StructureDefinition/Condition, http://hl7.org/fhir/StructureDefinition/Consent, http://hl7.org/fhir/StructureDefinition/ContactDetail, http://hl7.org/fhir/StructureDefinition/ContactPoint, http://hl7.org/fhir/StructureDefinition/Contract, http://hl7.org/fhir/StructureDefinition/Contributor, http://hl7.org/fhir/StructureDefinition/Count, http://hl7.org/fhir/StructureDefinition/Coverage, http://hl7.org/fhir/StructureDefinition/CoverageEligibilityRequest, http://hl7.org/fhir/StructureDefinition/CoverageEligibilityResponse, http://hl7.org/fhir/StructureDefinition/DataRequirement, http://hl7.org/fhir/StructureDefinition/DataType, http://hl7.org/fhir/StructureDefinition/DetectedIssue, http://hl7.org/fhir/StructureDefinition/Device, http://hl7.org/fhir/StructureDefinition/DeviceDefinition, http://hl7.org/fhir/StructureDefinition/DeviceMetric, http://hl7.org/fhir/StructureDefinition/DeviceRequest, http://hl7.org/fhir/StructureDefinition/DeviceUseStatement, http://hl7.org/fhir/StructureDefinition/DiagnosticReport, http://hl7.org/fhir/StructureDefinition/Distance, http://hl7.org/fhir/StructureDefinition/DocumentManifest, http://hl7.org/fhir/StructureDefinition/DocumentReference, http://hl7.org/fhir/StructureDefinition/DomainResource, http://hl7.org/fhir/StructureDefinition/Dosage, http://hl7.org/fhir/StructureDefinition/Duration, http://hl7.org/fhir/StructureDefinition/ElementDefinition, http://hl7.org/fhir/StructureDefinition/Encounter, http://hl7.org/fhir/StructureDefinition/Endpoint, http://hl7.org/fhir/StructureDefinition/EnrollmentRequest, http://hl7.org/fhir/StructureDefinition/EnrollmentResponse, http://hl7.org/fhir/StructureDefinition/EpisodeOfCare, http://hl7.org/fhir/StructureDefinition/EventDefinition, http://hl7.org/fhir/StructureDefinition/Evidence, http://hl7.org/fhir/StructureDefinition/EvidenceReport, http://hl7.org/fhir/StructureDefinition/EvidenceVariable, http://hl7.org/fhir/StructureDefinition/ExampleScenario, http://hl7.org/fhir/StructureDefinition/ExplanationOfBenefit, http://hl7.org/fhir/StructureDefinition/Expression, http://hl7.org/fhir/StructureDefinition/Extension, http://hl7.org/fhir/StructureDefinition/FamilyMemberHistory, http://hl7.org/fhir/StructureDefinition/Flag, http://hl7.org/fhir/StructureDefinition/Goal, http://hl7.org/fhir/StructureDefinition/GraphDefinition, http://hl7.org/fhir/StructureDefinition/Group, http://hl7.org/fhir/StructureDefinition/GuidanceResponse, http://hl7.org/fhir/StructureDefinition/HealthcareService, http://hl7.org/fhir/StructureDefinition/HumanName, http://hl7.org/fhir/StructureDefinition/Identifier, http://hl7.org/fhir/StructureDefinition/ImagingStudy, http://hl7.org/fhir/StructureDefinition/Immunization, http://hl7.org/fhir/StructureDefinition/ImmunizationEvaluation, http://hl7.org/fhir/StructureDefinition/ImmunizationRecommendation, http://hl7.org/fhir/StructureDefinition/ImplementationGuide, http://hl7.org/fhir/StructureDefinition/Ingredient, http://hl7.org/fhir/StructureDefinition/InsurancePlan, http://hl7.org/fhir/StructureDefinition/Invoice, http://hl7.org/fhir/StructureDefinition/Library, http://hl7.org/fhir/StructureDefinition/Linkage, http://hl7.org/fhir/StructureDefinition/List, http://hl7.org/fhir/StructureDefinition/Location, http://hl7.org/fhir/StructureDefinition/ManufacturedItemDefinition, http://hl7.org/fhir/StructureDefinition/MarketingStatus, http://hl7.org/fhir/StructureDefinition/Measure, http://hl7.org/fhir/StructureDefinition/MeasureReport, http://hl7.org/fhir/StructureDefinition/Media, http://hl7.org/fhir/StructureDefinition/Medication, http://hl7.org/fhir/StructureDefinition/MedicationAdministration, http://hl7.org/fhir/StructureDefinition/MedicationDispense, http://hl7.org/fhir/StructureDefinition/MedicationKnowledge, http://hl7.org/fhir/StructureDefinition/MedicationRequest, http://hl7.org/fhir/StructureDefinition/MedicationStatement, http://hl7.org/fhir/StructureDefinition/MedicinalProductDefinition, http://hl7.org/fhir/StructureDefinition/MessageDefinition, http://hl7.org/fhir/StructureDefinition/MessageHeader, http://hl7.org/fhir/StructureDefinition/Meta, http://hl7.org/fhir/StructureDefinition/MolecularSequence, http://hl7.org/fhir/StructureDefinition/Money, http://hl7.org/fhir/StructureDefinition/NamingSystem, http://hl7.org/fhir/StructureDefinition/Narrative, http://hl7.org/fhir/StructureDefinition/NutritionOrder, http://hl7.org/fhir/StructureDefinition/NutritionProduct, http://hl7.org/fhir/StructureDefinition/Observation, http://hl7.org/fhir/StructureDefinition/ObservationDefinition, http://hl7.org/fhir/StructureDefinition/OperationDefinition, http://hl7.org/fhir/StructureDefinition/OperationOutcome, http://hl7.org/fhir/StructureDefinition/Organization, http://hl7.org/fhir/StructureDefinition/OrganizationAffiliation, http://hl7.org/fhir/StructureDefinition/PackagedProductDefinition, http://hl7.org/fhir/StructureDefinition/ParameterDefinition, http://hl7.org/fhir/StructureDefinition/Parameters, http://hl7.org/fhir/StructureDefinition/Patient, http://hl7.org/fhir/StructureDefinition/PaymentNotice, http://hl7.org/fhir/StructureDefinition/PaymentReconciliation, http://hl7.org/fhir/StructureDefinition/Period, http://hl7.org/fhir/StructureDefinition/Person, http://hl7.org/fhir/StructureDefinition/PlanDefinition, http://hl7.org/fhir/StructureDefinition/Population, http://hl7.org/fhir/StructureDefinition/Practitioner, http://hl7.org/fhir/StructureDefinition/PractitionerRole, http://hl7.org/fhir/StructureDefinition/Procedure, http://hl7.org/fhir/StructureDefinition/ProdCharacteristic, http://hl7.org/fhir/StructureDefinition/ProductShelfLife, http://hl7.org/fhir/StructureDefinition/Provenance, http://hl7.org/fhir/StructureDefinition/Quantity, http://hl7.org/fhir/StructureDefinition/Questionnaire, http://hl7.org/fhir/StructureDefinition/QuestionnaireResponse, http://hl7.org/fhir/StructureDefinition/Range, http://hl7.org/fhir/StructureDefinition/Ratio, http://hl7.org/fhir/StructureDefinition/RatioRange, http://hl7.org/fhir/StructureDefinition/Reference, http://hl7.org/fhir/StructureDefinition/RegulatedAuthorization, http://hl7.org/fhir/StructureDefinition/RelatedArtifact, http://hl7.org/fhir/StructureDefinition/RelatedPerson, http://hl7.org/fhir/StructureDefinition/RequestGroup, http://hl7.org/fhir/StructureDefinition/ResearchDefinition, http://hl7.org/fhir/StructureDefinition/ResearchElementDefinition, http://hl7.org/fhir/StructureDefinition/ResearchStudy, http://hl7.org/fhir/StructureDefinition/ResearchSubject, http://hl7.org/fhir/StructureDefinition/RiskAssessment, http://hl7.org/fhir/StructureDefinition/SampledData, http://hl7.org/fhir/StructureDefinition/Schedule, http://hl7.org/fhir/StructureDefinition/SearchParameter, http://hl7.org/fhir/StructureDefinition/ServiceRequest, http://hl7.org/fhir/StructureDefinition/Signature, http://hl7.org/fhir/StructureDefinition/Slot, http://hl7.org/fhir/StructureDefinition/Specimen, http://hl7.org/fhir/StructureDefinition/SpecimenDefinition, http://hl7.org/fhir/StructureDefinition/StructureDefinition, http://hl7.org/fhir/StructureDefinition/StructureMap, http://hl7.org/fhir/StructureDefinition/Subscription, http://hl7.org/fhir/StructureDefinition/SubscriptionStatus, http://hl7.org/fhir/StructureDefinition/SubscriptionTopic, http://hl7.org/fhir/StructureDefinition/Substance, http://hl7.org/fhir/StructureDefinition/SubstanceDefinition, http://hl7.org/fhir/StructureDefinition/SupplyDelivery, http://hl7.org/fhir/StructureDefinition/SupplyRequest, http://hl7.org/fhir/StructureDefinition/Task, http://hl7.org/fhir/StructureDefinition/TerminologyCapabilities, http://hl7.org/fhir/StructureDefinition/TestReport, http://hl7.org/fhir/StructureDefinition/TestScript, http://hl7.org/fhir/StructureDefinition/Timing, http://hl7.org/fhir/StructureDefinition/TriggerDefinition, http://hl7.org/fhir/StructureDefinition/UsageContext, http://hl7.org/fhir/StructureDefinition/ValueSet, http://hl7.org/fhir/StructureDefinition/VerificationResult, http://hl7.org/fhir/StructureDefinition/VisionPrescription, http://hl7.org/fhir/StructureDefinition/base64Binary, http://hl7.org/fhir/StructureDefinition/boolean, http://hl7.org/fhir/StructureDefinition/canonical, http://hl7.org/fhir/StructureDefinition/code, http://hl7.org/fhir/StructureDefinition/date, http://hl7.org/fhir/StructureDefinition/dateTime, http://hl7.org/fhir/StructureDefinition/decimal, http://hl7.org/fhir/StructureDefinition/id, http://hl7.org/fhir/StructureDefinition/instant, http://hl7.org/fhir/StructureDefinition/integer, http://hl7.org/fhir/StructureDefinition/markdown, http://hl7.org/fhir/StructureDefinition/oid, http://hl7.org/fhir/StructureDefinition/positiveInt, http://hl7.org/fhir/StructureDefinition/string, http://hl7.org/fhir/StructureDefinition/time, http://hl7.org/fhir/StructureDefinition/unsignedInt, http://hl7.org/fhir/StructureDefinition/uri, http://hl7.org/fhir/StructureDefinition/url, http://hl7.org/fhir/StructureDefinition/uuid, http://hl7.org/fhir/StructureDefinition/xhtml]',
    <String>[]
  ),
  (
    "gender.memberOf('http://x')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.ofType(HumanName)',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.ofType(FHIR.HumanName)',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'name.as(HumanName)',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    'deceased.as(System.Boolean)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'deceased.ofType(System.Boolean)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.ofType(Foo)',
    'SINGLETON',
    '[http://hl7.org/fhir/StructureDefinition/Foo]',
    <String>[]
  ),
  (
    'name.family.lower()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.family.upper()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    "name.family.indexOf('a')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    "name.family.startsWith('a')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    "name.family.matches('a')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    "name.family.replace('a', 'b')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    "name.family.replaceMatches('a', 'b')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.family.trim()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    "name.family.encode('base64')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.family.toInteger()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    'name.family.toDecimal()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Decimal]',
    <String>[]
  ),
  (
    'name.family.toQuantity()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Quantity]',
    <String>[]
  ),
  (
    'active.toString()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'birthDate.toDateTime()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.DateTime]',
    <String>[]
  ),
  (
    'name.family.convertsToInteger()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.empty()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.isDistinct()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.allTrue()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.all(given.exists())',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.exists(given.exists())',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.where(given.exists()).family',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/string]',
    <String>[]
  ),
  (
    'now()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.DateTime]',
    <String>[]
  ),
  (
    'today().toString()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'name.family.hasValue()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.family.length() + name.given.count()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    '(name | telecom).count()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    'name.given.first().length()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    "iif(active, 1, 'a')",
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer, http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    'iif(active, name)',
    'ORDERED',
    '[http://hl7.org/fhir/StructureDefinition/HumanName]',
    <String>[]
  ),
  (
    r'active.iif($this, 1, 2)',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Integer]',
    <String>[]
  ),
  (
    'name.count().toString()',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.String]',
    <String>[]
  ),
  (
    '1 = 1',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    '1 ~ 1.0',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name = name',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.family in name.given',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'name.given contains name.family',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    '1 < 2',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    '@2020 < @2021',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    '1 implies active',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
  (
    'active xor active',
    'SINGLETON',
    '[http://hl7.org/fhirpath/System.Boolean]',
    <String>[]
  ),
];

void main() {
  late FHIRPathEngine engine;

  setUpAll(() async {
    final cache = CanonicalResourceCache();
    for (final f in Directory('test/fixtures/check_types_r4b')
        .listSync()
        .whereType<File>()) {
      cache.see(
        StructureDefinition.fromJson(
          jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
        ),
      );
    }
    engine = await FHIRPathEngine.create(WorkerContext(resourceCache: cache));
    engine.fpContext.allowPolymorphicNames = false;
  });

  for (final (expression, status, expected, args) in _cases) {
    test(expression, () async {
      Future<TypeDetails> check() => engine.check(
            Object(),
            resourceType: 'Patient',
            context: 'Patient',
            expressionString: expression,
          );
      if (status == null) {
        await expectLater(
          check,
          throwsA(
            isA<PathEngineException>().having(
              (e) => e.message,
              'message',
              allOf([
                startsWith(expected),
                for (final a in args) contains(a),
              ]),
            ),
          ),
        );
      } else {
        final t = await check();
        expect(
          '${t.collectionStatus?.name.toUpperCase()} ${t.describe()}',
          '$status $expected',
        );
      }
    });
  }
}
